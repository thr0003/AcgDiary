import 'dart:convert';
import 'dart:io';

import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/services/sync/sync_baseline.dart';

/// 一条字段的差异。
///
/// 三方值：`baseText`（上次同步成功时）/ `localText`（本机现在）/
/// `remoteText`（云端现在）。没有基线时 `baseText` 为空，界面就只显示两列。
class SyncFieldDiff {
  const SyncFieldDiff({
    required this.label,
    required this.localText,
    required this.remoteText,
    this.baseText = '',
    this.clash = false,
  });

  final String label;
  final String baseText;
  final String localText;
  final String remoteText;

  /// 本机和云端都相对基线改了这个字段，而且改成了不同的值 —— 真撞车。
  final bool clash;

  Map<String, dynamic> toJson() => {
    'label': label,
    'base': baseText,
    'local': localText,
    'remote': remoteText,
    'clash': clash,
  };

  factory SyncFieldDiff.fromJson(Map<String, dynamic> json) => SyncFieldDiff(
    label: '${json['label'] ?? ''}',
    baseText: '${json['base'] ?? ''}',
    localText: '${json['local'] ?? ''}',
    remoteText: '${json['remote'] ?? ''}',
    clash: json['clash'] == true,
  );
}

/// 一条记录相对基线的变化类型。
enum SyncChangeKind {
  added('新增'),
  modified('修改'),
  removed('删除'),

  /// 没有基线时的「不同」：只知道两边不一样，不知道是谁改的。
  unknown('不同');

  const SyncChangeKind(this.label);

  final String label;
}

/// 一条记录在各边的状态。
class SyncRecordDiff {
  const SyncRecordDiff({
    required this.module,
    required this.id,
    required this.title,
    this.hasBase = false,
    this.hasLocal = false,
    this.hasRemote = false,
    this.localKind,
    this.remoteKind,
    this.fields = const [],
    this.otherKeys = const [],
    this.clashKeys = const [],
    this.baseUpdatedAt = 0,
    this.localUpdatedAt = 0,
    this.remoteUpdatedAt = 0,
  });

  /// 归属模块，给人看的名字：番剧档案 / 日记 / 计划表 / 从夯到拉 / 最佳盘点 / 定时提醒。
  final String module;
  final String id;

  /// 记录标题（番剧名 / 日记标题 / 计划名…），找不到就退回 id。
  final String title;

  /// 这条记录在基线里 / 本机 / 云端存不存在。
  final bool hasBase;
  final bool hasLocal;
  final bool hasRemote;

  /// 本机相对基线的变化；null = 本机没动过这条。
  final SyncChangeKind? localKind;

  /// 云端相对基线的变化；null = 云端没动过这条。
  final SyncChangeKind? remoteKind;

  /// 逐字段（只列能叫出名字的字段）。
  final List<SyncFieldDiff> fields;

  /// 叫不出名字、但确实变了的字段名（封面链接、简介这类）。
  final List<String> otherKeys;

  /// 两边都改了、而且没改成同一个值的字段（含 [otherKeys] 里的原始键名）。
  final List<String> clashKeys;

  /// 这条记录在各边最后一次被改动的时间。
  final int baseUpdatedAt;
  final int localUpdatedAt;
  final int remoteUpdatedAt;

  bool get localChanged => localKind != null;
  bool get remoteChanged => remoteKind != null;

  /// 两边都改了这条（不一定同一字段）。
  bool get bothChanged => localChanged && remoteChanged;

  bool get clash => clashKeys.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'module': module,
    'id': id,
    'title': title,
    'hasBase': hasBase,
    'hasLocal': hasLocal,
    'hasRemote': hasRemote,
    'localKind': localKind?.name,
    'remoteKind': remoteKind?.name,
    'baseUpdatedAt': baseUpdatedAt,
    'localUpdatedAt': localUpdatedAt,
    'remoteUpdatedAt': remoteUpdatedAt,
    'fields': fields.map((field) => field.toJson()).toList(),
    'otherKeys': otherKeys,
    'clashKeys': clashKeys,
  };

  factory SyncRecordDiff.fromJson(Map<String, dynamic> json) {
    final rawFields = json['fields'];
    final rawOther = json['otherKeys'];
    final rawClash = json['clashKeys'];
    // 旧版（会话 FN）的记录只有 `state`，没有 hasLocal / hasRemote。
    final legacyState = '${json['state'] ?? ''}';
    final hasLocal =
        json['hasLocal'] as bool? ??
        (legacyState != 'remoteOnly' && legacyState != '');
    final hasRemote =
        json['hasRemote'] as bool? ??
        (legacyState != 'localOnly' && legacyState != '');
    return SyncRecordDiff(
      module: '${json['module'] ?? ''}',
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      hasBase: json['hasBase'] == true,
      hasLocal: hasLocal,
      hasRemote: hasRemote,
      localKind: _kind(json['localKind']),
      remoteKind: _kind(json['remoteKind']),
      baseUpdatedAt: _asInt(json['baseUpdatedAt']),
      localUpdatedAt: _asInt(json['localUpdatedAt']),
      remoteUpdatedAt: _asInt(json['remoteUpdatedAt']),
      fields: rawFields is List
          ? [
              for (final item in rawFields)
                if (item is Map)
                  SyncFieldDiff.fromJson(Map<String, dynamic>.from(item)),
            ]
          : const [],
      otherKeys: rawOther is List
          ? rawOther.map((item) => '$item').toList()
          : const [],
      clashKeys: rawClash is List
          ? rawClash.map((item) => '$item').toList()
          : const [],
    );
  }

  static SyncChangeKind? _kind(dynamic value) {
    for (final kind in SyncChangeKind.values) {
      if (kind.name == value) return kind;
    }
    return null;
  }
}

/// 一次「云端和本地都有改动」的完整记录。
///
/// 有基线时回答的是「**本机哪些改动还没上传**」和「云端改了哪些」；
/// 没有基线（刚升级到这一版、或基线丢了）时退回旧口径：本机现值 vs 云端现值。
class SyncConflictReport {
  SyncConflictReport({
    required this.at,
    required this.localDevice,
    required this.remoteDevice,
    required this.remoteUpdatedAt,
    required this.localCount,
    required this.remoteCount,
    required this.diffs,
    this.hasBaseline = false,
    this.baselineAt = 0,
    this.localChanges = 0,
    this.remoteChanges = 0,
    this.clashCount = 0,
    this.outcome = '',
  });

  /// 判定成冲突的时刻（本机时间）。
  final int at;

  final String localDevice;
  final String remoteDevice;

  /// 云端 meta 的更新时间。
  final int remoteUpdatedAt;

  final int localCount;
  final int remoteCount;

  /// 逐条差异，最多 [kMaxDiffsPerReport] 条。
  final List<SyncRecordDiff> diffs;

  /// 比对时有没有「上次同步成功」的基线。没有的话只能说「两边不同」。
  final bool hasBaseline;

  /// 基线是什么时候存的 = 上次同步成功的时刻。
  final int baselineAt;

  /// 本机相对基线改过几条（= 还没上传的改动条数）。
  final int localChanges;

  /// 云端相对基线改过几条。
  final int remoteChanges;

  /// 两边都改了、而且改在同一字段的条数。
  final int clashCount;

  /// 用户最后怎么处理的；空表示还没选 / 那次同步中断了。
  final String outcome;

  bool get truncated => diffs.length >= kMaxDiffsPerReport;

  /// 本机改过的（含两边都改的）——「本机未上传」那一组。
  List<SyncRecordDiff> get localDiffs => [
    for (final diff in diffs)
      if (diff.localChanged) diff,
  ];

  /// 只有云端改过、本机没碰的 —— 选「以本地为准」时会被丢掉的那批。
  List<SyncRecordDiff> get remoteOnlyDiffs => [
    for (final diff in diffs)
      if (diff.remoteChanged && !diff.localChanged) diff,
  ];

  SyncConflictReport copyWith({String? outcome}) => SyncConflictReport(
    at: at,
    localDevice: localDevice,
    remoteDevice: remoteDevice,
    remoteUpdatedAt: remoteUpdatedAt,
    localCount: localCount,
    remoteCount: remoteCount,
    diffs: diffs,
    hasBaseline: hasBaseline,
    baselineAt: baselineAt,
    localChanges: localChanges,
    remoteChanges: remoteChanges,
    clashCount: clashCount,
    outcome: outcome ?? this.outcome,
  );

  Map<String, dynamic> toJson() => {
    'at': at,
    'localDevice': localDevice,
    'remoteDevice': remoteDevice,
    'remoteUpdatedAt': remoteUpdatedAt,
    'localCount': localCount,
    'remoteCount': remoteCount,
    'hasBaseline': hasBaseline,
    'baselineAt': baselineAt,
    'localChanges': localChanges,
    'remoteChanges': remoteChanges,
    'clashCount': clashCount,
    'outcome': outcome,
    'diffs': diffs.map((diff) => diff.toJson()).toList(),
  };

  factory SyncConflictReport.fromJson(Map<String, dynamic> json) {
    final rawDiffs = json['diffs'];
    final diffs = rawDiffs is List
        ? [
            for (final item in rawDiffs)
              if (item is Map)
                SyncRecordDiff.fromJson(Map<String, dynamic>.from(item)),
          ]
        : <SyncRecordDiff>[];
    final rawLocalChanges = json['localChanges'];
    final rawRemoteChanges = json['remoteChanges'];
    return SyncConflictReport(
      at: _asInt(json['at']),
      localDevice: '${json['localDevice'] ?? ''}',
      remoteDevice: '${json['remoteDevice'] ?? ''}',
      remoteUpdatedAt: _asInt(json['remoteUpdatedAt']),
      localCount: _asInt(json['localCount']),
      remoteCount: _asInt(json['remoteCount']),
      hasBaseline: json['hasBaseline'] == true,
      baselineAt: _asInt(json['baselineAt']),
      // 旧记录（会话 FN）没有这几个计数，按 diffs 兜底，别显示成 0。
      localChanges: rawLocalChanges == null
          ? diffs.where((diff) => diff.localChanged).length
          : _asInt(rawLocalChanges),
      remoteChanges: rawRemoteChanges == null
          ? diffs.where((diff) => diff.remoteChanged).length
          : _asInt(rawRemoteChanges),
      clashCount: _asInt(json['clashCount']),
      outcome: '${json['outcome'] ?? ''}',
      diffs: diffs,
    );
  }
}

/// 一次冲突最多记多少条差异。够看清「哪几部 / 哪几篇」了，再多也没人翻。
const int kMaxDiffsPerReport = 200;

/// 最多保留多少次冲突记录。超出就丢最旧的。
const int kMaxConflictReports = 20;

/// 冲突记录的落盘与读取。
///
/// 单独一个小 JSON，不进 Hive：它不属于「用户数据」，删全部数据时跟着
/// `AppDataReset` 一起清，也不需要参与任何备份 / 同步。
class SyncConflictLog {
  SyncConflictLog._();

  static const fileName = 'sync_conflict_reports.json';

  static Future<File> _file() async =>
      File('${await AppPaths.supportPath()}${Platform.pathSeparator}$fileName');

  static Future<List<SyncConflictReport>> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return <SyncConflictReport>[];
      final text = await file.readAsString();
      if (text.trim().isEmpty) return <SyncConflictReport>[];
      final map = jsonDecode(text);
      final raw = map is Map ? map['reports'] : null;
      if (raw is! List) return <SyncConflictReport>[];
      final reports = <SyncConflictReport>[
        for (final item in raw)
          if (item is Map)
            SyncConflictReport.fromJson(Map<String, dynamic>.from(item)),
      ];
      // 新的在最前，读的时候顺手排一次，防止手工改过文件。
      reports.sort((a, b) => b.at.compareTo(a.at));
      return reports;
    } catch (e) {
      KazumiLogger().w('Sync: 读取冲突记录失败', error: e);
      return <SyncConflictReport>[];
    }
  }

  /// 记一次冲突（最新的排最前，超出 [kMaxConflictReports] 丢最旧的）。
  static Future<void> append(SyncConflictReport report) async {
    try {
      final reports = await load();
      // 同一个时刻重复写（选完结果再写一次）时按 at 覆盖，不产生两条。
      reports.removeWhere((item) => item.at == report.at);
      reports.insert(0, report);
      if (reports.length > kMaxConflictReports) {
        reports.removeRange(kMaxConflictReports, reports.length);
      }
      await _write(reports);
    } catch (e) {
      KazumiLogger().w('Sync: 写冲突记录失败', error: e);
    }
  }

  /// 用户选完之后把结果补到那次记录上（以本地为准 / 以云端为准 / 先不同步）。
  static Future<void> setOutcome(int at, String outcome) async {
    try {
      final reports = await load();
      final index = reports.indexWhere((item) => item.at == at);
      if (index < 0) return;
      reports[index] = reports[index].copyWith(outcome: outcome);
      await _write(reports);
    } catch (e) {
      KazumiLogger().w('Sync: 更新冲突记录结果失败', error: e);
    }
  }

  static Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (e) {
      KazumiLogger().w('Sync: 清空冲突记录失败', error: e);
    }
  }

  static Future<void> _write(List<SyncConflictReport> reports) async {
    final file = await _file();
    await file.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'version': 2,
        'reports': reports.map((report) => report.toJson()).toList(),
      }),
      flush: true,
    );
  }
}

/// 三方对比，产出 [SyncConflictReport]。
///
/// 有基线（`baseline != null`）时按「基线 → 本机 / 云端」算变化；
/// 没基线时退回「本机现值 vs 云端现值」，只说明两边不一样，不假装知道谁改的。
class SyncConflictDiff {
  SyncConflictDiff._();

  static SyncConflictReport build({
    required Map<String, dynamic> localMap,
    required Map<String, dynamic> remoteMap,
    required SyncBaseline? baseline,
    required String localDevice,
    required String remoteDevice,
    required int remoteUpdatedAt,
    required int localCount,
    required int remoteCount,
  }) {
    final baseMap = baseline?.map;
    final hasBaseline = baseMap != null;
    final diffs = <SyncRecordDiff>[];
    var localChanges = 0;
    var remoteChanges = 0;
    var clashCount = 0;

    for (final spec in _specs) {
      final localById = _byId(spec, _items(localMap, spec.listPath));
      final remoteById = _byId(spec, _items(remoteMap, spec.listPath));
      final baseById = hasBaseline
          ? _byId(spec, _items(baseMap, spec.listPath))
          : const <String, Map<String, dynamic>>{};
      final ids = <String>{
        ...localById.keys,
        ...remoteById.keys,
        ...baseById.keys,
      };

      for (final id in ids) {
        final diff = _compare(
          spec: spec,
          id: id,
          base: baseById[id],
          local: localById[id],
          remote: remoteById[id],
          hasBaseline: hasBaseline,
        );
        if (diff == null) continue;
        if (diff.localChanged) localChanges++;
        if (diff.remoteChanged) remoteChanges++;
        if (diff.clash) clashCount++;
        if (diffs.length < kMaxDiffsPerReport) diffs.add(diff);
      }
    }

    // 同一模块聚在一起，读起来才像「番剧 3 条 / 日记 1 条」。
    final moduleOrder = {for (final spec in _specs) spec.module: spec.order};
    diffs.sort((a, b) {
      final byModule = (moduleOrder[a.module] ?? 99).compareTo(
        moduleOrder[b.module] ?? 99,
      );
      if (byModule != 0) return byModule;
      final byLocal = (b.localChanged ? 1 : 0).compareTo(a.localChanged ? 1 : 0);
      if (byLocal != 0) return byLocal;
      return a.title.compareTo(b.title);
    });

    return SyncConflictReport(
      at: DateTime.now().millisecondsSinceEpoch,
      localDevice: localDevice,
      remoteDevice: remoteDevice,
      remoteUpdatedAt: remoteUpdatedAt,
      localCount: localCount,
      remoteCount: remoteCount,
      hasBaseline: hasBaseline,
      baselineAt: baseline?.at ?? 0,
      localChanges: localChanges,
      remoteChanges: remoteChanges,
      clashCount: clashCount,
      diffs: diffs,
    );
  }

  /// 比一条记录。三方（或两方）完全一样返回 null。
  static SyncRecordDiff? _compare({
    required _RecordSpec spec,
    required String id,
    required Map<String, dynamic>? base,
    required Map<String, dynamic>? local,
    required Map<String, dynamic>? remote,
    required bool hasBaseline,
  }) {
    SyncChangeKind? localKind;
    SyncChangeKind? remoteKind;
    var fields = const <SyncFieldDiff>[];
    var otherKeys = const <String>[];
    var clashKeys = const <String>[];

    if (hasBaseline) {
      // ---- 有基线：本机改了什么、云端改了什么，分开算。
      localKind = _kindOf(base: base, side: local, sideIsLocal: true);
      remoteKind = _kindOf(base: base, side: remote, sideIsLocal: false);
      if (localKind == null && remoteKind == null) return null;

      // 三方都在 → 逐字段摆出来（本机删了 / 云端删了这类，类型本身就说明问题）。
      if (base != null && local != null && remote != null) {
        final three = _threeWay(spec, base, local, remote);
        fields = three.fields;
        otherKeys = three.otherKeys;
        clashKeys = three.clashKeys;
      }
    } else {
      // ---- 没基线：只能比「本机现值 vs 云端现值」。
      if (local != null && remote != null) {
        if (!_anyChange(local, remote)) return null;
        final two = _twoWay(spec, local, remote);
        fields = two.fields;
        otherKeys = two.otherKeys;
        localKind = SyncChangeKind.unknown;
        remoteKind = SyncChangeKind.unknown;
      } else if (local != null) {
        localKind = SyncChangeKind.unknown;
      } else {
        remoteKind = SyncChangeKind.unknown;
      }
    }

    final titleSource = local ?? remote ?? base;
    return SyncRecordDiff(
      module: spec.module,
      id: id,
      title: titleSource == null ? id : spec.titleOf(titleSource),
      hasBase: base != null,
      hasLocal: local != null,
      hasRemote: remote != null,
      localKind: localKind,
      remoteKind: remoteKind,
      fields: fields,
      otherKeys: otherKeys,
      clashKeys: clashKeys,
      baseUpdatedAt: _asInt(base?['updatedAt']),
      localUpdatedAt: _asInt(local?['updatedAt']),
      remoteUpdatedAt: _asInt(remote?['updatedAt']),
    );
  }

  static SyncChangeKind? _kindOf({
    required Map<String, dynamic>? base,
    required Map<String, dynamic>? side,
    required bool sideIsLocal,
  }) {
    if (side == null && base == null) return null;
    if (side == null) return SyncChangeKind.removed;
    if (base == null) return SyncChangeKind.added;
    if (!_anyChange(base, side)) return null;
    return SyncChangeKind.modified;
  }

  /// 三方逐字段：基线 / 本机 / 云端。只留「至少有一边相对基线变了」的字段。
  static ({List<SyncFieldDiff> fields, List<String> otherKeys, List<String> clashKeys})
  _threeWay(
    _RecordSpec spec,
    Map<String, dynamic> base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final fields = <SyncFieldDiff>[];
    final otherKeys = <String>[];
    final clashKeys = <String>[];
    final labeled = <String>{};

    for (final field in spec.fields) {
      labeled.add(field.key);
      final baseValue = base[field.key];
      final localValue = local[field.key];
      final remoteValue = remote[field.key];
      final localChanged = !_sameValue(baseValue, localValue);
      final remoteChanged = !_sameValue(baseValue, remoteValue);
      if (!localChanged && !remoteChanged) continue;
      // 两边都改、而且改成不一样的值 → 真撞车；改成同一个值不算。
      final clash = localChanged && remoteChanged && !_sameValue(localValue, remoteValue);
      fields.add(
        SyncFieldDiff(
          label: field.label,
          baseText: field.format(baseValue),
          localText: field.format(localValue),
          remoteText: field.format(remoteValue),
          clash: clash,
        ),
      );
      if (clash) clashKeys.add(field.label);
    }

    for (final key in {...base.keys, ...local.keys, ...remote.keys}) {
      if (_ignoredKeys.contains(key) || labeled.contains(key)) continue;
      final baseValue = base[key];
      final localValue = local[key];
      final remoteValue = remote[key];
      final localChanged = !_sameValue(baseValue, localValue);
      final remoteChanged = !_sameValue(baseValue, remoteValue);
      if (!localChanged && !remoteChanged) continue;
      otherKeys.add(key);
      if (localChanged && remoteChanged && !_sameValue(localValue, remoteValue)) {
        clashKeys.add(key);
      }
    }

    return (fields: fields, otherKeys: otherKeys, clashKeys: clashKeys);
  }

  /// 两方逐字段（无基线时）：本机 vs 云端。
  static ({List<SyncFieldDiff> fields, List<String> otherKeys}) _twoWay(
    _RecordSpec spec,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final fields = <SyncFieldDiff>[];
    final otherKeys = <String>[];
    final labeled = <String>{};

    for (final field in spec.fields) {
      labeled.add(field.key);
      final localValue = local[field.key];
      final remoteValue = remote[field.key];
      if (_sameValue(localValue, remoteValue)) continue;
      fields.add(
        SyncFieldDiff(
          label: field.label,
          localText: field.format(localValue),
          remoteText: field.format(remoteValue),
        ),
      );
    }

    for (final key in {...local.keys, ...remote.keys}) {
      if (_ignoredKeys.contains(key) || labeled.contains(key)) continue;
      if (_sameValue(local[key], remote[key])) continue;
      otherKeys.add(key);
    }

    return (fields: fields, otherKeys: otherKeys);
  }

  /// 这些字段「必然每台设备不同」或「只是时间戳」，比它们只会制造假冲突。
  static const _ignoredKeys = {
    'updatedAt',
    'createdAt',
    'statusUpdatedAt',
    // 封面本地副本：文件名约定相同，但真换了机器解析结果就是不一样。
    'coverLocalPath',
    // 模糊日期是辅助排序的派生值，跟着 startDate / finishDate 一起变。
    'approxYear',
    'approxMonth',
    'approxDay',
    'finishApproxYear',
    'finishApproxMonth',
    'finishApproxDay',
    // 备份头，两边本来就会不同。
    'format',
    'version',
    'exportedAt',
  };

  /// 忽略掉「只是为了排序/时间」的字段之后，两份内容有没有实质变化。
  static bool _anyChange(Map<String, dynamic> base, Map<String, dynamic> side) {
    for (final key in {...base.keys, ...side.keys}) {
      if (_ignoredKeys.contains(key)) continue;
      if (!_sameValue(base[key], side[key])) return true;
    }
    return false;
  }

  static Map<String, Map<String, dynamic>> _byId(
    _RecordSpec spec,
    List<Map<String, dynamic>> items,
  ) {
    final result = <String, Map<String, dynamic>>{};
    for (final item in items) {
      final id = spec.idOf(item);
      if (id.isEmpty) continue;
      result[id] = item;
    }
    return result;
  }

  static List<Map<String, dynamic>> _items(
    Map<String, dynamic> map,
    String path,
  ) {
    dynamic node = map;
    for (final part in path.split('.')) {
      if (node is! Map) return <Map<String, dynamic>>[];
      node = node[part];
    }
    if (node is! List) return <Map<String, dynamic>>[];
    return [
      for (final item in node)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }
}

class _FieldSpec {
  const _FieldSpec(this.key, this.label, this.format);

  final String key;
  final String label;
  final String Function(dynamic value) format;
}

class _RecordSpec {
  const _RecordSpec({
    required this.module,
    required this.order,
    required this.listPath,
    required this.idKey,
    required this.titleOf,
    required this.fields,
  });

  final String module;
  final int order;
  final String listPath;
  final String idKey;
  final String Function(Map<String, dynamic> json) titleOf;
  final List<_FieldSpec> fields;

  String idOf(Map<String, dynamic> json) => '${json[idKey] ?? ''}';
}

final List<_RecordSpec> _specs = [
  _RecordSpec(
    module: '番剧档案',
    order: 0,
    listPath: 'anime',
    idKey: 'key',
    titleOf: (json) => _firstText([json['titleCn'], json['titleOriginal']]),
    fields: [
      _FieldSpec('titleCn', '标题', _text),
      _FieldSpec('titleOriginal', '原名', _text),
      // 备份里叫 `status`（值是 AnimeStatus.value），不是 `statusValue`。
      _FieldSpec('status', '状态', _status),
      _FieldSpec('personalRating', '我的评分', _rating),
      _FieldSpec('startDate', '开始看', _date),
      _FieldSpec('finishDate', '看完', _date),
      _FieldSpec('memory', '回忆', _longText),
      _FieldSpec('reviews', '简评', _reviewList),
      _FieldSpec('shortReview', '旧简评', _longText),
      _FieldSpec('personalTags', '主观标签', _tagList),
      _FieldSpec('tags', '客观标签', _tagList),
      _FieldSpec('score', '站点评分', _score),
      _FieldSpec('airDate', '放送日期', _date),
      _FieldSpec('favorite', '星标', _bool),
    ],
  ),
  _RecordSpec(
    module: '日记',
    order: 1,
    listPath: 'diaries',
    idKey: 'id',
    titleOf: (json) =>
        _firstText([json['title'], json['date'], json['id']]),
    fields: [
      _FieldSpec('title', '标题', _text),
      _FieldSpec('content', '正文', _longText),
      _FieldSpec('date', '日期', _date),
      _FieldSpec('animeKeys', '关联番剧', _tagList),
      _FieldSpec('images', '配图', _nameList),
      _FieldSpec('startedAt', '开始写', _date),
      _FieldSpec('finishedAt', '完成于', _date),
    ],
  ),
  _RecordSpec(
    module: '计划表',
    order: 2,
    listPath: 'plans',
    idKey: 'id',
    titleOf: (json) => _firstText([json['name'], json['id']]),
    fields: [
      _FieldSpec('name', '名称', _text),
      _FieldSpec('entryKeys', '条目', _countList),
      _FieldSpec('sortOrder', '排序', _text),
    ],
  ),
  _RecordSpec(
    module: '从夯到拉',
    order: 3,
    listPath: 'widgets.tierLists',
    idKey: 'id',
    titleOf: (json) => _firstText([json['name'], json['id']]),
    fields: [
      _FieldSpec('name', '名称', _text),
      _FieldSpec('tiers', '档位', _countList),
      _FieldSpec('pool', '备选', _countList),
      _FieldSpec('sortOrder', '排序', _text),
    ],
  ),
  _RecordSpec(
    module: '最佳盘点',
    order: 4,
    listPath: 'widgets.awardProjects',
    idKey: 'id',
    titleOf: (json) => _firstText([json['name'], json['id']]),
    fields: [
      _FieldSpec('name', '名称', _text),
      _FieldSpec('awards', '奖项', _countList),
      _FieldSpec('rows', '行数', _text),
      _FieldSpec('cols', '列数', _text),
    ],
  ),
  _RecordSpec(
    module: '定时提醒',
    order: 5,
    listPath: 'widgets.reminders',
    idKey: 'id',
    titleOf: (json) => _firstText([json['title'], json['id']]),
    fields: [
      _FieldSpec('title', '标题', _text),
      _FieldSpec('subtitle', '副标题', _text),
      _FieldSpec('weekday', '星期', _text),
      _FieldSpec('hour', '时', _text),
      _FieldSpec('minute', '分', _text),
      _FieldSpec('enabled', '启用', _bool),
    ],
  ),
];

// ------------------------------------------------------------ 取值与格式化

int _asInt(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

/// 深比较：数字按数值比（`8` 与 `8.0` 算同一个），其余按 JSON 文本比。
bool _sameValue(dynamic a, dynamic b) {
  if (a is num && b is num) return a.toDouble() == b.toDouble();
  if (a is Map || a is List || b is Map || b is List) {
    return jsonEncode(a) == jsonEncode(b);
  }
  return '${a ?? ''}' == '${b ?? ''}';
}

String _firstText(List<dynamic> values) {
  for (final value in values) {
    final text = '${value ?? ''}'.trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

String _clip(String text, int max) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= max) return flat;
  return '${flat.substring(0, max)}…';
}

String _text(dynamic value) {
  final text = '${value ?? ''}'.trim();
  return text.isEmpty ? '—' : _clip(text, 40);
}

String _longText(dynamic value) {
  final text = '${value ?? ''}'.trim();
  if (text.isEmpty) return '—';
  return _clip(text, 60);
}

String _date(dynamic value) {
  final text = '${value ?? ''}'.trim();
  return text.isEmpty ? '—' : text;
}

String _bool(dynamic value) => value == true ? '是' : '否';

String _rating(dynamic value) {
  final rating = value is num ? value.toDouble() : -1.0;
  if (rating < 0) return '未评分';
  return rating == rating.roundToDouble()
      ? '${rating.toInt()}'
      : rating.toStringAsFixed(1);
}

/// Bangumi 均分：0 表示抓不到分，不是「0 分」。
String _score(dynamic value) {
  final score = value is num ? value.toDouble() : 0.0;
  if (score <= 0) return '—';
  return score == score.roundToDouble()
      ? '${score.toInt()}'
      : score.toStringAsFixed(1);
}

String _status(dynamic value) {
  final status = AnimeStatus.fromValue(_asInt(value));
  // 1 = 退役的「新番预备」，别假装它是「想看」。
  if (_asInt(value) == 1) return '（退役状态 1）';
  return status.label;
}

String _tagList(dynamic value) {
  if (value is! List || value.isEmpty) return '—';
  return _clip(value.map((item) => '$item').join('、'), 40);
}

String _nameList(dynamic value) {
  if (value is! List || value.isEmpty) return '—';
  return '${value.length} 项 · ${_clip(value.map((item) => '$item').join('、'), 36)}';
}

String _countList(dynamic value) {
  if (value is! List) return '—';
  return '${value.length} 项';
}

String _reviewList(dynamic value) {
  if (value is! List || value.isEmpty) return '—';
  final texts = [
    for (final item in value)
      if (item is Map) '${item['text'] ?? ''}'.trim(),
  ].where((text) => text.isNotEmpty);
  if (texts.isEmpty) return '${value.length} 条（空）';
  return _clip('${value.length} 条：${texts.join(' / ')}', 60);
}

/// 冲突记录里给用户看的时间：`12-13 09:12`。
///
/// **不带年份**是故意的：冲突只会发生在最近几次同步之间，年份对判断没帮助，
/// 反而把行撑长。
String conflictTimeLabel(int milliseconds) {
  if (milliseconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

/// 列表头用：`2026-12-13 14:33`。
String conflictDateTimeLabel(int milliseconds) {
  if (milliseconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
