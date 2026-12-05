import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/utils/file_names.dart';

/// WebDAV 同步的三块「元信息」：本机状态、远端提交标记、内容指纹。
///
/// 设计见 `docs/WebDAV同步方案.md`（一期）。要记住的三句话：
///
/// 1. **指纹**只回答「库跟上次比变了没有」，不带内容，所以只有十几 KB 级别的
///    字符串，不占流量；
/// 2. **`sync_state.json` 是本机的**，丢了不影响数据，只影响「这次算不算首次」；
/// 3. **`kanfan-riji-meta.json` 在远端**，是提交标记：它指向的快照一定已经传完。
class SyncState {
  SyncState({
    required this.deviceId,
    this.lastLocalHash = '',
    this.lastRemoteHash = '',
    this.lastLocalModules = const <String, String>{},
    this.lastSyncAt = 0,
  });

  /// 本机短 ID（6 位），只写进远端 meta 便于排查「这次是谁传的」。
  final String deviceId;

  /// 上次同步成功时**本机库内容**的指纹。
  ///
  /// 与 [lastRemoteHash] 必须分开记。会话 EL 之前只有一个 `lastSyncedHash`，
  /// 两个事实共用一个值，于是整份替换后一旦「本机重建出的内容」与
  /// 「远端文件的指纹」不完全相同（模型补默认值、字段顺序等），这台设备就
  /// 会**永久**认为自己有未上传的改动 —— 之后云端任何一次变更都会升级成
  /// 「两边都有改动」的假冲突。用户 2026-12-05 平板上遇到的就是这个。
  String lastLocalHash;

  /// 上次同步成功时**云端 meta 里记录的指纹**。
  String lastRemoteHash;

  /// 上次同步成功时各模块的指纹，**只用于诊断**「到底是哪个模块变了」，
  /// 不参与任何判断。见 `SyncFingerprint.moduleHashes`。
  Map<String, String> lastLocalModules;

  int lastSyncAt;

  /// 有没有和远端对齐过（决定要不要走「空库直接替换」，还是走保护性的合并）。
  bool get hasBaseline => lastRemoteHash.isNotEmpty || lastLocalHash.isNotEmpty;

  static const String fileName = 'sync_state.json';

  static SyncState? _cached;

  static Future<SyncState> load() async {
    final cached = _cached;
    if (cached != null) return cached;

    var state = SyncState(deviceId: _randomDeviceId());
    try {
      final file = File(await _path());
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          final id = '${decoded['deviceId'] ?? ''}'.trim();
          final at = decoded['lastSyncAt'];
          // 老文件只有 lastSyncedHash：两边都取它，语义上等于「那时本机与
          // 云端一致」，与旧行为等价。
          final legacy = '${decoded['lastSyncedHash'] ?? ''}'.trim();
          final local = '${decoded['lastLocalHash'] ?? ''}'.trim();
          final remote = '${decoded['lastRemoteHash'] ?? ''}'.trim();
          final modulesRaw = decoded['lastLocalModules'];
          state = SyncState(
            deviceId: id.isEmpty ? state.deviceId : id,
            lastLocalHash: local.isEmpty ? legacy : local,
            lastRemoteHash: remote.isEmpty ? legacy : remote,
            lastLocalModules: <String, String>{
              if (modulesRaw is Map)
                for (final entry in modulesRaw.entries)
                  '${entry.key}': '${entry.value}',
            },
            lastSyncAt: at is num ? at.toInt() : 0,
          );
        }
      }
    } catch (e) {
      // 读不出来就当没有：下面按「本地库空不空」判断是不是首次，不会误清数据。
      KazumiLogger().w('Sync: 读取 sync_state.json 失败，按未对齐处理', error: e);
    }
    _cached = state;
    return state;
  }

  Future<void> save() async {
    _cached = this;
    try {
      final text = const JsonEncoder.withIndent('  ').convert({
        'deviceId': deviceId,
        'lastLocalHash': lastLocalHash,
        'lastRemoteHash': lastRemoteHash,
        // 留着给可能降级的旧包一个能读的值，不影响判断。
        'lastSyncedHash': lastLocalHash,
        'lastLocalModules': lastLocalModules,
        'lastSyncAt': lastSyncAt,
      });
      await File(await _path()).writeAsString(text, flush: true);
    } catch (e) {
      KazumiLogger().w('Sync: 写入 sync_state.json 失败', error: e);
    }
  }

  /// 记下「两边现在一致了」。**只有真正上传 / 替换成功之后才能调用。**
  ///
  /// [localHash] 是**本机库现状**的指纹，[remoteHash] 是**云端 meta** 的指纹。
  /// 正常两者相同；整份替换后允许不同（本机重建出的内容与远端文件有细微差异
  /// 时），那不算「本机有改动」。
  Future<void> commit({
    required String localHash,
    required String remoteHash,
    Map<String, String>? localModules,
  }) async {
    lastLocalHash = localHash;
    lastRemoteHash = remoteHash;
    if (localModules != null) lastLocalModules = localModules;
    lastSyncAt = DateTime.now().millisecondsSinceEpoch;
    await save();
  }

  static Future<String> _path() async {
    final support = await AppPaths.supportPath();
    return '$support${Platform.pathSeparator}$fileName';
  }

  static String _randomDeviceId() {
    final random = Random.secure();
    final value = List<int>.generate(3, (_) => random.nextInt(256));
    return value.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// 远端的提交标记，几百字节，同步时**先读它**就能判断远端改没改。
class RemoteMeta {
  const RemoteMeta({
    this.version = 0,
    this.hash = '',
    this.updatedAt = 0,
    this.device = '',
    this.counts = const <String, int>{},
  });

  static const String format = 'kanfan-riji-meta';

  /// 每成功上传一次 +1，**只给人看**，不参与任何判断。
  final int version;

  /// 真正的判断依据：远端快照的内容指纹。
  final String hash;

  final int updatedAt;
  final String device;

  /// 各模块条数，给「空库闸门」用 —— 不下载快照就能知道云端有多少条。
  final Map<String, int> counts;

  int get total {
    var sum = 0;
    for (final value in counts.values) {
      sum += value;
    }
    return sum;
  }

  String get shortHash => hash.length > 6 ? hash.substring(0, 6) : hash;

  static RemoteMeta? tryParse(String text) {
    if (text.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final formatValue = decoded['format'];
      // 没有 format 字段的（手工放的文件）也接受，只要能读出 hash。
      if (formatValue != null && formatValue != format) return null;
      final countsRaw = decoded['counts'];
      final counts = <String, int>{};
      if (countsRaw is Map) {
        countsRaw.forEach((key, value) {
          if (value is num) counts['$key'] = value.toInt();
        });
      }
      final version = decoded['version'];
      final updatedAt = decoded['updatedAt'];
      return RemoteMeta(
        version: version is num ? version.toInt() : 0,
        hash: '${decoded['hash'] ?? ''}'.trim(),
        updatedAt: updatedAt is num ? updatedAt.toInt() : 0,
        device: '${decoded['device'] ?? ''}',
        counts: counts,
      );
    } catch (_) {
      return null;
    }
  }

  String encode() => const JsonEncoder.withIndent('  ').convert({
        'format': format,
        'version': version,
        'hash': hash,
        'updatedAt': updatedAt,
        'device': device,
        'counts': counts,
      });
}

/// 内容指纹：整库 → 16 位字符串。
///
/// 归一化（[normalize]）抹掉三类**不该让指纹变**的东西，否则闸门会永久失效：
///
/// - `exportedAt`：`exportMap()` 每次都写当前时间；
/// - `reminders[].lastFiredKey`：设备本地的「今天弹过没」，不是内容；
/// - 图片字段里的**绝对路径**：Windows 与 Android 天生不同，换机更不同
///   （统一取 basename，与 `BackupImages.rewritePaths` 改写的字段对齐）。
///
/// 另外把各模块按主键排序，避免两台设备写入顺序不同导致「假变更」。
class SyncFingerprint {
  SyncFingerprint._();

  static String hash(Map<String, dynamic> map) {
    final normalized = normalize(map);
    final digest = sha256.convert(utf8.encode(jsonEncode(normalized)));
    // 64 位（16 个十六进制字符）：一千万条记录才需要考虑碰撞。
    return digest.toString().substring(0, 16);
  }

  /// 不改变传入的 map，返回一份只用于算指纹的深拷贝。
  static Map<String, dynamic> normalize(Map<String, dynamic> map) {
    Map<String, dynamic> copy;
    try {
      copy = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(map)) as Map,
      );
    } catch (_) {
      return <String, dynamic>{};
    }
    copy.remove('exportedAt');

    final anime = _maps(copy['anime']);
    for (final item in anime) {
      if (item.containsKey('coverLocalPath')) {
        item['coverLocalPath'] = _baseName(item['coverLocalPath']);
      }
    }
    anime.sort((a, b) => '${a['key']}'.compareTo('${b['key']}'));
    if (copy.containsKey('anime')) copy['anime'] = anime;

    final diaries = _maps(copy['diaries']);
    for (final item in diaries) {
      final images = item['images'];
      if (images is List) {
        item['images'] = [for (final image in images) _baseName(image)];
      }
    }
    diaries.sort((a, b) {
      final byDate = '${a['date']}'.compareTo('${b['date']}');
      return byDate != 0 ? byDate : '${a['id']}'.compareTo('${b['id']}');
    });
    if (copy.containsKey('diaries')) copy['diaries'] = diaries;

    final plans = _maps(copy['plans']);
    plans.sort((a, b) => '${a['id']}'.compareTo('${b['id']}'));
    if (copy.containsKey('plans')) copy['plans'] = plans;

    final widgets = copy['widgets'];
    if (widgets is Map) {
      final tiers = _maps(widgets['tierLists']);
      for (final project in tiers) {
        // 注意：`_maps` 每次都返回新的 list 与新 map，改完必须显式写回，
        // 否则归一化结果被丢掉（这里曾漏过 `project['tiers'] = groups`）。
        final groups = _maps(project['tiers']);
        for (final group in groups) {
          final items = _maps(group['items']);
          for (final item in items) {
            if (item.containsKey('imagePath')) {
              item['imagePath'] = _baseName(item['imagePath']);
            }
          }
          group['items'] = items;
        }
        project['tiers'] = groups;
        final pool = _maps(project['pool']);
        for (final item in pool) {
          if (item.containsKey('imagePath')) {
            item['imagePath'] = _baseName(item['imagePath']);
          }
        }
        project['pool'] = pool;
      }
      tiers.sort((a, b) => '${a['id']}'.compareTo('${b['id']}'));
      widgets['tierLists'] = tiers;

      final awards = _maps(widgets['awardProjects']);
      for (final project in awards) {
        final items = _maps(project['awards']);
        for (final item in items) {
          if (item.containsKey('coverPath')) {
            item['coverPath'] = _baseName(item['coverPath']);
          }
        }
        project['awards'] = items;
      }
      awards.sort((a, b) => '${a['id']}'.compareTo('${b['id']}'));
      widgets['awardProjects'] = awards;

      final reminders = _maps(widgets['reminders']);
      for (final item in reminders) {
        // 「今天这条弹过没」是本机运行状态，不是内容。
        item.remove('lastFiredKey');
      }
      reminders.sort((a, b) => '${a['id']}'.compareTo('${b['id']}'));
      widgets['reminders'] = reminders;
    }
    return copy;
  }

  /// 各模块条数，写进远端 meta 给「空库闸门」用。
  static Map<String, int> counts(Map<String, dynamic> map) {
    final widgets = map['widgets'];
    final widgetMap = widgets is Map ? widgets : const {};
    return {
      'anime': _length(map['anime']),
      'diaries': _length(map['diaries']),
      'plans': _length(map['plans']),
      'tierLists': _length(widgetMap['tierLists']),
      'awardProjects': _length(widgetMap['awardProjects']),
      'reminders': _length(widgetMap['reminders']),
    };
  }

  static int total(Map<String, dynamic> map) {
    var sum = 0;
    for (final value in counts(map).values) {
      sum += value;
    }
    return sum;
  }

  /// 各模块**各自**的指纹，只给诊断日志用：出问题时能直接说是哪个模块变了，
  /// 而不是只看到一个整体 hash 不同。
  ///
  /// 与 [hash] 同源（都走 [normalize]），但不参与任何同步判断。
  static Map<String, String> moduleHashes(Map<String, dynamic> map) {
    final normalized = normalize(map);
    String digestOf(Object? value) => sha256
        .convert(utf8.encode(jsonEncode(value)))
        .toString()
        .substring(0, 12);

    final out = <String, String>{};
    for (final key in const ['anime', 'diaries', 'plans']) {
      out[key] = digestOf(normalized[key]);
    }
    final widgets = normalized['widgets'];
    if (widgets is Map) {
      for (final key in const ['tierLists', 'awardProjects', 'reminders']) {
        out['widgets.$key'] = digestOf(widgets[key]);
      }
    } else {
      out['widgets'] = digestOf(widgets);
    }
    return out;
  }

  static List<Map<String, dynamic>> _maps(Object? raw) {
    if (raw is! List) return <Map<String, dynamic>>[];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  static int _length(Object? raw) => raw is List ? raw.length : 0;

  /// 取路径最后一段，**刻意不用 `p.basename`**（它在 Android 上切不动
  /// `C:\...`，两端算出的名字会不同 → 「只差路径」的假变更）。
  ///
  /// 实现在 `utils/file_names.dart`，与 `BackupImages`、`CoverPaths` 共用
  /// 同一份规则：三种路径归一化必须完全一致，否则同步的缺图判断会错位。
  static String _baseName(Object? raw) => baseNameOf('${raw ?? ''}');
}
