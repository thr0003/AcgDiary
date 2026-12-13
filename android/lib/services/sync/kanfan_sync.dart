import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:acg_diary/navigation.dart';
import 'package:acg_diary/services/library/backup_images.dart';
import 'package:acg_diary/services/library/backup_service.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/sync_baseline.dart';
import 'package:acg_diary/services/sync/sync_conflict_report.dart';
import 'package:acg_diary/services/sync/sync_state.dart';
import 'package:dio/dio.dart' show InterceptorsWrapper;
import 'package:webdav_client/webdav_client.dart' as webdav;

enum SyncOutcome {
  failed,
  notConfigured,

  /// 两边一致，什么都没做（连图片都不碰）。
  upToDate,

  /// 以云端为准，整份替换了本地。
  pulledOnly,

  /// 上传了本地快照。
  pushedOnly,

  /// 两边都有改动时的合并结果（只在没有同步记录时用）。
  merged,

  /// 本地有改动但这次只拉不推 / 用户选择先不同步。
  skipped,
}

/// 两边都改过时，用户的选择。
enum SyncConflictChoice {
  /// 以云端为准：整份替换本地，丢掉本地还没上传的改动。
  cloud,

  /// 以本地为准：整份上传，覆盖云端。
  local,

  /// 这次先不同步。
  skip,
}

/// 「两边都改了」时要给用户看的信息。
class SyncConflict {
  const SyncConflict({
    required this.localCount,
    required this.remoteCount,
    required this.remoteDevice,
    required this.remoteUpdatedAt,
    this.hasBaseline = false,
    this.localChanges = 0,
    this.remoteChanges = 0,
    this.clashCount = 0,
    this.diffCount = 0,
  });

  final int localCount;
  final int remoteCount;
  final String remoteDevice;
  final int remoteUpdatedAt;

  /// 比对时有没有「上次同步成功」的基线。
  final bool hasBaseline;

  /// 本机相对基线改过几条 = 还没上传的改动条数。
  final int localChanges;

  /// 云端相对基线改过几条。
  final int remoteChanges;

  /// 两边都改了、而且改在同一字段的条数。
  final int clashCount;

  /// 没有基线时的差异条数（只影响弹窗上那句话）。
  final int diffCount;

  /// 有没有算出来可展示的明细。
  bool get hasDetail => hasBaseline ? localChanges + remoteChanges > 0 : diffCount > 0;
}

typedef SyncConflictResolver = Future<SyncConflictChoice> Function(
  SyncConflict conflict,
);

class SyncReport {
  const SyncReport({
    required this.outcome,
    this.remoteChanged = 0,
    this.remoteSkipped = 0,
    this.imagesUp = 0,
    this.imagesDown = 0,
    this.replaced = false,
    this.message = '',
    this.records = 0,
    this.remoteVersion = 0,
  });

  final SyncOutcome outcome;
  final int remoteChanged;
  final int remoteSkipped;
  final int imagesUp;
  final int imagesDown;

  /// 这次是否整份替换了本地库（页面可据此决定要不要重建）。
  final bool replaced;
  final String message;

  /// 这次真正搬动的记录条数（上传 = 本地全量，替换 / 合并 = 落地的条数）。
  ///
  /// 只给结果弹窗写摘要用，不参与任何判断。
  final int records;

  /// 上传成功后云端的版本号（给人看，判断不依赖它）。
  final int remoteVersion;

  bool get isSuccess =>
      outcome == SyncOutcome.upToDate ||
      outcome == SyncOutcome.merged ||
      outcome == SyncOutcome.pulledOnly ||
      outcome == SyncOutcome.pushedOnly ||
      outcome == SyncOutcome.skipped;
}

/// WebDAV 同步（一期：指纹闸门 + 整份替换）。
///
/// 完整设计见 `docs/WebDAV同步方案.md`。核心只有一句话：
///
/// > 上传前先比指纹，一样就什么都不做；不一样就整份传；
/// > 另一台设备发现远端变了，就整份下载替换。
///
/// 「删除能同步」不是额外做的功能，而是整份替换的自然结果：传的是
/// 「现在完整长什么样」，云端没有的条目，替换之后就没了。
///
/// 远端布局（与快照同层，`_resolvePrefix` 决定是 URL 目录还是兜底子目录）：
///
/// ```
/// kanfan-riji-backup.json.gz   快照，gzip 压缩；解压后格式与导出完全一致
/// kanfan-riji-meta.json        提交标记：hash / version / counts（后写，不压缩）
/// kanfan-riji-images/          图片，按文件名增量，一张图一生只传一次
/// ```
///
/// 图片永远不会整批重传：上传只传远端没有的，下载只下本机没有的。
class KanfanSync {
  KanfanSync._();

  static final KanfanSync instance = KanfanSync._();

  /// 远端快照文件名。
  ///
  /// 会话 EL 起改用 **gzip 压缩**（`.json.gz`）：1 MB 的 JSON 压到 130～200 KB，
  /// 上传耗时、月度流量、失败时白费的字节一起降一个量级。
  ///
  /// 内容格式一字未变（解压后仍是原来的 JSON），`meta.hash` 依然按**解压后**
  /// 的文本算，所以指纹、版本比对、增量判断全部不受影响。
  static const remoteFileName = 'kanfan-riji-backup.json.gz';
  static const remoteMetaName = 'kanfan-riji-meta.json';

  /// 远端图片目录，与备份 JSON 同级。
  static const remoteImagesDir = 'kanfan-riji-images';

  /// 备用落点目录名。
  ///
  /// 有的服务（坚果云 `https://dav.jianguoyun.com/dav/`）**根目录不接受文件**，
  /// 往里 PUT 直接 404；必须落到某个子目录。URL 里已经带了子目录时永远不会用到它。
  static const fallbackDir = 'kanfan-riji';

  webdav.Client? _client;

  /// 本轮同步实际发出的 HTTP 请求数（诊断用，界面只在失败时显示）。
  ///
  /// 存在的意义：把「是不是我们请求太多」从猜变成数。坚果云免费版给的是
  /// 600 次 / 30 分钟，而我们一次同步只有十来次 —— 有了这个数字，再遇到
  /// 503 就能当场判断「不是额度问题」还是「真被我们打爆了」。
  int _requests = 0;

  int get lastRequestCount => _requests;

  /// 被服务端限流后先安静多久。
  ///
  /// 坚果云的口径是「30 分钟内 600 次请求」，所以过了这个窗口额度就恢复；
  /// 但**在窗口内继续点**只会把封锁续命（越点越久）。手动同步也拦，
  /// 因为用户连点正是最常见的封号原因。
  static const rateLimitCooldown = Duration(minutes: 30);

  /// 远端路径前缀，正常为空字符串（= URL 指向的目录）。
  /// 判定为「根目录不能放文件」时会变成 `kanfan-riji/`。
  String _prefix = '';
  bool _prefixReady = false;

  /// 本轮是否「安静模式」（启动自动同步）：替换后不强行回首页，
  /// 免得把用户刚打开的页面弹掉。
  bool _silent = false;

  String _p(String name) => '$_prefix$name';

  bool get isConfigured =>
      GStorage.getSetting(AppSettings.webdavUrl).trim().isNotEmpty;

  webdav.Client _buildClient() {
    final url = GStorage.getSetting(AppSettings.webdavUrl).trim();
    final username = GStorage.getSetting(AppSettings.webdavUsername).trim();
    final password = GStorage.getSetting(AppSettings.webdavPassword);
    if (url.isEmpty) {
      throw const SyncException('请先在设置里填写 WebDAV 服务器地址');
    }
    final client = webdav.newClient(
      url,
      user: username,
      password: password,
      debug: false,
    );
    client.setHeaders({'accept-charset': 'utf-8'});
    client.c.options.contentType = 'application/json';
    // 只在最外层数请求：webdav_client 每次读写会先发一个 OPTIONS，数出来
    // 才看得见真实开销（一次「读」= 2 个请求，「写」= 3 个）。
    client.c.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (options, handler) {
          _requests++;
          handler.next(options);
        },
      ),
    );
    _client = client;
    // 换了地址 / 账号，前缀要重新判定。
    _prefix = '';
    _prefixReady = false;
    return client;
  }

  Future<void> _prepare() async {
    final client = _client ?? _buildClient();
    try {
      await client.ping();
    } catch (e) {
      _client = null;
      throw SyncException('连接 WebDAV 失败：${_friendly(e)}');
    }
    await _resolvePrefix(client);
  }

  /// 判定远端文件放在 URL 目录本身还是落到 [fallbackDir] 子目录。
  ///
  /// 顺序：
  /// 1. URL 目录里已有备份 JSON → 沿用（老布局，不动）；
  /// 2. `<url>/kanfan-riji/` 里已有 → 用子目录；
  /// 3. 两处都没有（第一次同步）→ 探一下该目录收不收文件：
  ///    PUT 一个小探针，成功就删掉并用当前目录；被拒（404 / 405 / 403）就用子目录。
  ///
  /// 探针只有 2 字节，且每个 client 生命周期只探一次。
  Future<void> _resolvePrefix(webdav.Client client) async {
    if (_prefixReady) return;

    if (await _canRead(client, remoteFileName)) {
      _prefix = '';
      _prefixReady = true;
      return;
    }
    if (await _canRead(client, '$fallbackDir/$remoteFileName')) {
      _prefix = '$fallbackDir/';
      _prefixReady = true;
      return;
    }

    if (await _rootAcceptsFiles(client)) {
      _prefix = '';
    } else {
      _prefix = '$fallbackDir/';
      try {
        await client.mkdir(fallbackDir);
      } catch (_) {
        // 目录已存在（405）或并发创建，都当成功。
      }
    }
    _prefixReady = true;
    KazumiLogger().i('Sync: 远端落点前缀 "$_prefix"');
  }

  /// 远端有没有这个文件。
  ///
  /// 用 `readProps`（Depth: 0）而不是 `read`：后者会把整个快照下下来，
  /// 每次冷启动都要白拉 66 KB 以上。
  ///
  /// **只有「不存在」才返回 false**。限流 / 认证 / 超时一律上抛：把它们当成
  /// 「文件不存在」，`_resolvePrefix` 就会以为这是第一次同步，接着去 PUT 探针、
  /// 建目录、上传快照 —— 在限流窗口里继续撞，还可能覆盖云端。
  Future<bool> _canRead(webdav.Client client, String name) async {
    try {
      await client.readProps(name);
      return true;
    } catch (e) {
      if (_isAbsent(e)) return false;
      throw SyncException('读取云端 $name 失败：${_friendly(e)}');
    }
  }

  /// URL 指向的目录能不能直接放文件。
  ///
  /// 只有「目录拒绝接收文件」（404 / 405 / 403）才返回 false；
  /// 网络不通、认证失败这类错误继续往上抛，避免把配置问题误判成目录限制。
  Future<bool> _rootAcceptsFiles(webdav.Client client) async {
    const probe = 'kanfan-write-probe.txt';
    final file = File(
      '${await AppPaths.supportPath()}${Platform.pathSeparator}$probe',
    );
    try {
      await file.writeAsString('ok', flush: true);
      await client.writeFromFile(file.path, probe);
    } catch (e) {
      if (_looksLikeRefusal(e)) return false;
      rethrow;
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    try {
      await client.remove(probe);
    } catch (_) {}
    return true;
  }

  /// 服务端「不允许在这个位置放文件」的几种典型响应。
  bool _looksLikeRefusal(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('404') ||
        text.contains('not found') ||
        text.contains('405') ||
        text.contains('not allowed') ||
        text.contains('403') ||
        text.contains('forbidden') ||
        text.contains('409');
  }

  /// 这个错误是不是「文件 / 目录确实不存在」。
  ///
  /// 同步里所有 `catch → null / false / 空集` 的地方都必须先过这一关，否则
  /// 会出现最危险的一类误判：
  ///
  /// ```
  /// 503 限流 → 读 meta 失败 → 被当成「云端是空的」→ 上传本地快照
  ///          → 云端数据被这台机器整个覆盖
  /// ```
  ///
  /// 只有 404 / 409 才是「没有」；503 / 429（限流）、401 / 403（认证）、
  /// 超时 / 断网，都是「问不出来」，必须上抛。
  bool _isAbsent(Object error) {
    final text = error.toString().toLowerCase();
    const notAbsent = [
      '503',
      '429',
      '401',
      '403',
      '500',
      '502',
      'blockedtemporarily',
      'too many requests',
      'rate limit',
      'timeout',
      'timed out',
      'connection',
      'socket',
    ];
    for (final mark in notAbsent) {
      if (text.contains(mark)) return false;
    }
    return text.contains('404') ||
        text.contains('409') ||
        text.contains('not found') ||
        text.contains('no such file') ||
        text.contains('does not exist');
  }

  /// 是不是「服务端让你别来了」（限流 / 配额）。
  ///
  /// 认两种来源：底层原始异常里的 503 / 429 / BlockedTemporarily，
  /// 以及已经被 [_friendly] 翻成人话之后的文案（[_rateLimitedMark]）。
  /// 后者是必要的：一旦包成 [SyncException]，状态码就不在字符串里了，
  /// 只认原文会漏掉「在上传途中被限流」这种情况。
  bool _isRateLimited(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('503') ||
        text.contains('429') ||
        text.contains('blockedtemporarily') ||
        text.contains('too many requests') ||
        text.contains('rate limit') ||
        text.contains(_rateLimitedMark);
  }

  static const _rateLimitedMark = '云端暂时拒绝了请求';

  /// 把底层异常翻成人话。技术细节留在日志里，弹窗只给人看能怎么办。
  String _friendly(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('503') ||
        text.contains('blockedtemporarily') ||
        text.contains('too many requests') ||
        text.contains('rate limit')) {
      return '$_rateLimitedMark（这段时间请求太多），等约 30 分钟再试；'
          '同时确认没有别的程序在用同一个账号';
    }
    if (text.contains('401') || text.contains('403')) {
      return '账号或密码被拒绝，请检查 WebDAV 的应用密码（不是登录密码）';
    }
    if (text.contains('timeout') || text.contains('timed out')) {
      return '连接超时，检查网络后重试';
    }
    return _short(error);
  }

  /// 设置页「测试连接」：只 ping，不探落点、不碰数据。
  Future<void> testConnection() async {
    final client = _buildClient();
    try {
      await client.ping();
    } catch (e) {
      _client = null;
      throw SyncException('连接失败：${_friendly(e)}');
    }
    _client = client;
  }

  /// 启动时自动执行（仅当已配置且开启自动同步）。
  ///
  /// **只拉不推**：本地有未上传的改动时什么都不做，等用户手动同步。
  Future<SyncReport> syncOnStartup() async {
    if (!isConfigured) {
      return const SyncReport(outcome: SyncOutcome.notConfigured);
    }
    if (!GStorage.getSetting(AppSettings.webdavAutoSync)) {
      return const SyncReport(outcome: SyncOutcome.notConfigured);
    }
    return syncNow(pushAfterPull: false, silent: true);
  }

  /// 正在跑的那一轮同步（串行锁）。
  ///
  /// 启动自动同步和用户手动点可以在同一时刻发生，而这个类是一个单例、
  /// `_client` / `_prefix` / `_silent` 都是共享的：两轮同时跑会各发一整套
  /// 请求（配额翻倍，正是限流的推手），更糟的是「替换本地」和「上传快照」
  /// 可能交错，把两边都写坏。
  Future<SyncReport>? _active;

  /// 是否有同步正在进行。
  bool get isRunning => _active != null;

  /// 同步入口（对外唯一入口，自带串行保护）。
  ///
  /// [pushAfterPull] 为 false 时只做「拉」的动作（替换 / 合并），不上传。
  /// [onConflict] 在「两边都改过」时被调用；不传则按「这次先不同步」处理
  /// （启动自动同步就是这种，避免开机弹框）。
  Future<SyncReport> syncNow({
    bool pushAfterPull = true,
    bool silent = false,
    SyncConflictResolver? onConflict,
  }) async {
    final active = _active;
    if (active != null) {
      // 自动同步撞上手动同步：复用正在跑的那一轮，一个请求都不多发。
      if (silent) return active;
      return const SyncReport(
        outcome: SyncOutcome.failed,
        message: '上一次同步还没结束，稍等一下再试',
      );
    }
    final task = _runSync(
      pushAfterPull: pushAfterPull,
      silent: silent,
      onConflict: onConflict,
    );
    _active = task;
    try {
      final report = await task;
      // 同步真的成功了 → 冷却作废（可能只是刚才那一下被拒，账号已经恢复）。
      if (report.isSuccess &&
          GStorage.getSetting(AppSettings.webdavBlockedAt) != 0) {
        await GStorage.putSetting(AppSettings.webdavBlockedAt, 0);
      }
      return report;
    } finally {
      if (identical(_active, task)) _active = null;
    }
  }

  /// 真正干活的同步流程。**只由 [syncNow] 调用**（靠它的锁保证不并发）。
  Future<SyncReport> _runSync({
    required bool pushAfterPull,
    required bool silent,
    SyncConflictResolver? onConflict,
  }) async {
    _silent = silent;
    _requests = 0;
    if (!isConfigured) {
      return const SyncReport(
        outcome: SyncOutcome.notConfigured,
        message: '还没有配置 WebDAV',
      );
    }
    // 冷却期：上次被限流之后 30 分钟内，**启动自动同步直接跳过**。
    //
    // 只管自动这条线：它是背景行为，撞一次限流用户看不见，却会让封锁一直
    // 续着。手动点是用户的明确动作，必须立刻给结果 —— 拦着他只会更难排查。
    final waiting = silent ? _cooldownLeft() : null;
    if (waiting != null) {
      final minutes = waiting.inMinutes < 1 ? 1 : waiting.inMinutes;
      KazumiLogger().i('Sync: 冷却中，还有 $minutes 分钟，自动同步跳过');
      return SyncReport(
        outcome: SyncOutcome.skipped,
        message: '$_rateLimitedMark，冷却中还有约 $minutes 分钟，自动同步已跳过',
      );
    }
    try {
      await _prepare();
      final client = _client!;
      final images = _ImageSession(this, client);
      final state = await SyncState.load();

      final localMap = BackupService.buildMap();
      final localHash = SyncFingerprint.hash(localMap);
      final localTotal = SyncFingerprint.total(localMap);

      // 1. 先读几百字节的 meta，就能判断远端改没改。
      var meta = await _readMeta(client);
      Map<String, dynamic>? remoteMap;
      if (meta == null) {
        // 远端还是老布局（只有快照、没有 meta）：读一次快照补出基线。
        // 只在升级后的第一次同步发生，之后 meta 就在了。
        final text = await _tryRead(client, remoteFileName);
        if (text != null && text.trim().isNotEmpty) {
          try {
            remoteMap = BackupService.parseMap(text);
            meta = RemoteMeta(
              version: 1,
              hash: SyncFingerprint.hash(remoteMap),
              counts: SyncFingerprint.counts(remoteMap),
            );
            KazumiLogger().i(
              'Sync: 远端没有 meta，按快照补出基线 ${meta.shortHash}',
            );
          } catch (e) {
            KazumiLogger().w('Sync: 远端快照无法解析，按空远端处理', error: e);
            remoteMap = null;
            meta = null;
          }
        }
      }

      // 2. 远端空。
      if (meta == null || meta.hash.isEmpty) {
        if (localTotal == 0) {
          await state.commit(localHash: localHash, remoteHash: localHash);
          return const SyncReport(
            outcome: SyncOutcome.upToDate,
            message: '云端和本地都还没有数据',
          );
        }
        if (!pushAfterPull) {
          return const SyncReport(
            outcome: SyncOutcome.upToDate,
            message: '云端还是空的，下次手动同步会把本地数据传上去',
          );
        }
        return await _push(client, images, localMap, localHash, state, null);
      }

      // 3. 本地空 → 无条件以云端为准（首次对齐）。
      if (localTotal == 0) {
        return await _replace(
          client,
          images,
          meta,
          state,
          cachedRemote: remoteMap,
        );
      }

      // 4. 没有同步记录但有数据（重装 / 清数据 / 换机）→ 保护 2：只合并，绝不替换。
      if (!state.hasBaseline) {
        return await _mergeThenPush(
          client,
          images,
          meta,
          state,
          remoteMap,
          pushAfterPull,
        );
      }

      // 两个事实分开比：
      //   localChanged  = 本机内容 vs 上次同步时**本机**的内容
      //   remoteChanged = 云端 meta vs 上次同步时**云端**的 meta
      // 合成一个值比就会出「整份替换之后本机永久算作改过」的假变更。
      final localChanged = localHash != state.lastLocalHash;
      final remoteChanged = meta.hash != state.lastRemoteHash;
      if (localChanged) {
        _logLocalDrift(
          state,
          SyncFingerprint.moduleHashes(localMap),
          remoteChanged: remoteChanged,
        );
      }

      // 5. 两边都没动 → 一个字节都不传（这就是「连点两次不再白传」）。
      if (!localChanged && !remoteChanged) {
        await _ensureBaseline(localMap, localHash, state);
        return const SyncReport(
          outcome: SyncOutcome.upToDate,
          message: '已是最新，没有需要同步的改动',
        );
      }

      // 6. 只有云端变了 → 整份替换（删除因此能同步过来）。
      if (!localChanged && remoteChanged) {
        return await _replace(client, images, meta, state);
      }

      // 7. 只有本地变了。
      if (localChanged && !remoteChanged) {
        if (!pushAfterPull) {
          return const SyncReport(
            outcome: SyncOutcome.skipped,
            message: '本地有还没上传的改动，手动点一次同步即可上传',
          );
        }
        return await _pushOrBlocked(
          client,
          images,
          localMap,
          localHash,
          state,
          meta,
        );
      }

      // 8. 两边都改了：让用户决定。
      //
      // 弹窗上只有条数，看不出「到底改在哪儿」。所以**只在这一刻**把云端快照
      // 读下来（选「以云端为准」时正好复用同一份，不会多下一次），再跟本机的
      // **同步基线**（上次同步成功时存的内容）三方比一遍，写进本机的冲突记录，
      // 供「设置 → 存储与日志 → 同步冲突记录」翻。
      // 算不出来不算失败：同步该走还得走，只是明细入口里少了这一条。
      //
      // 只在**真要问用户**时才做（onConflict 非空）。启动自动同步（silent）
      // 撞上冲突只会「这次先不同步」，没人会看明细；要是也记一条，每次开机
      // 都多下一份快照、多一条一模一样的记录。
      var conflictRemote = remoteMap;
      SyncConflictReport? report;
      if (onConflict != null) {
        try {
          conflictRemote ??= BackupService.parseMap(await _readSnapshot(client));
          report = SyncConflictDiff.build(
            localMap: localMap,
            remoteMap: conflictRemote,
            baseline: await _loadBaseline(state),
            localDevice: state.deviceId,
            remoteDevice: meta.device,
            remoteUpdatedAt: meta.updatedAt,
            localCount: localTotal,
            remoteCount: meta.total,
          );
          await SyncConflictLog.append(report);
          KazumiLogger().i(
            'Sync: 冲突记录已写入 —— 本机未上传 ${report.localChanges} 条，'
            '云端改动 ${report.remoteChanges} 条'
            '${report.hasBaseline ? "" : "（无基线，只能比现值）"}',
          );
        } catch (e) {
          KazumiLogger().w('Sync: 计算冲突差异失败（不影响本次同步）', error: e);
          report = null;
        }
      }
      final conflict = SyncConflict(
        localCount: localTotal,
        remoteCount: meta.total,
        remoteDevice: meta.device,
        remoteUpdatedAt: meta.updatedAt,
        hasBaseline: report?.hasBaseline ?? false,
        localChanges: report?.localChanges ?? 0,
        remoteChanges: report?.remoteChanges ?? 0,
        clashCount: report?.clashCount ?? 0,
        diffCount: report?.diffs.length ?? 0,
      );
      final choice =
          onConflict == null ? SyncConflictChoice.skip : await onConflict(conflict);
      switch (choice) {
        case SyncConflictChoice.cloud:
          try {
            final result = await _replace(
              client,
              images,
              meta,
              state,
              cachedRemote: conflictRemote,
            );
            await _logConflictOutcome(report, choice, result: result);
            return result;
          } catch (e) {
            await _logConflictOutcome(report, choice);
            rethrow;
          }
        case SyncConflictChoice.local:
          try {
            final result = await _pushOrBlocked(
              client,
              images,
              localMap,
              localHash,
              state,
              meta,
            );
            await _logConflictOutcome(report, choice, result: result);
            return result;
          } catch (e) {
            await _logConflictOutcome(report, choice);
            rethrow;
          }
        case SyncConflictChoice.skip:
          await _logConflictOutcome(report, choice);
          return const SyncReport(
            outcome: SyncOutcome.skipped,
            message: '云端和本地都有改动，本次先不同步',
          );
      }
    } catch (e) {
      KazumiLogger().e('Sync: 同步失败（本轮 $_requests 个请求）', error: e);
      if (_isRateLimited(e)) {
        // 记下时间，接下来半小时谁点都不发请求。
        await GStorage.putSetting(
          AppSettings.webdavBlockedAt,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
      return SyncReport(
        outcome: SyncOutcome.failed,
        message: e is SyncException ? e.message : _friendly(e),
      );
    }
  }

  /// 冷却还剩多久；不在冷却期返回 null。
  Duration? _cooldownLeft() {
    final blockedAt = GStorage.getSetting(AppSettings.webdavBlockedAt);
    if (blockedAt <= 0) return null;
    final elapsed = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(blockedAt),
    );
    if (elapsed.isNegative) return null;
    final left = rateLimitCooldown - elapsed;
    return left > Duration.zero ? left : null;
  }

  /// 本机指纹与上次同步时不一致时，把「哪个模块变了」写进日志。
  ///
  /// **只记日志，不参与任何判断。** 价值在于：下次再出现「明明没改却报本地有
  /// 改动」，日志里会直接点名模块（`widgets.tierLists` 之类），不用再从终端
  /// 设备上翻 Hive 对比。
  void _logLocalDrift(
    SyncState state,
    Map<String, String> current, {
    required bool remoteChanged,
  }) {
    final before = state.lastLocalModules;
    final drifted = <String>[
      for (final entry in current.entries)
        if (before[entry.key] != null && before[entry.key] != entry.value)
          entry.key,
    ];
    KazumiLogger().w(
      'Sync: 本机指纹与上次不同 —— 变动模块='
      '${drifted.isEmpty ? "(首次或无基线)" : drifted.join(",")}；'
      '云端${remoteChanged ? "同时也有改动" : "没改"}',
    );
  }

  /// 把用户这次的选择补到冲突记录上。
  ///
  /// 记录的是「怎么处理的」，不是「同步成功」：选完以云端为准之后又被限流，
  /// 也要看得出来「当时选的是云端、但没做成」。
  Future<void> _logConflictOutcome(
    SyncConflictReport? report,
    SyncConflictChoice choice, {
    SyncReport? result,
  }) async {
    if (report == null) return;
    final label = switch (choice) {
      SyncConflictChoice.cloud => '以云端为准',
      SyncConflictChoice.local => '以本地为准',
      SyncConflictChoice.skip => '这次先不同步',
    };
    String outcome;
    if (choice == SyncConflictChoice.skip) {
      outcome = label;
    } else if (result == null) {
      outcome = '$label（同步失败，可重试）';
    } else if (!result.isSuccess) {
      outcome = '$label（未完成：${result.message}）';
    } else {
      outcome = '$label（已生效）';
    }
    await SyncConflictLog.setOutcome(report.at, outcome);
  }

  // ---------------------------------------------------------------- 基线

  /// 读本机基线，并跟同步记录核对指纹。
  ///
  /// 对不上号就当没有（宁可只说「两边不同」，也不拿过期的基线去列出错的
  /// 「本机未上传」）。正常情况下两者是同一时刻写下的，永远相等。
  Future<SyncBaseline?> _loadBaseline(SyncState state) async {
    final baseline = await SyncBaselineStore.load();
    if (baseline == null) {
      // 文件坏了 / 版本不认识：删掉，让下次同步成功后（含「已是最新」那条
      // 的补写）重新生成一份，否则 `_ensureBaseline` 会一直被这个坏文件挡住。
      if (await SyncBaselineStore.exists()) await SyncBaselineStore.clear();
      return null;
    }
    if (baseline.hash == state.lastLocalHash) return baseline;
    KazumiLogger().w(
      'Sync: 基线指纹 ${baseline.hash} 与同步记录的 ${state.lastLocalHash} 不一致，'
      '按无基线处理',
    );
    return null;
  }

  /// 同步成功后把本机现值存成基线（下次冲突时就靠它算「本机未上传」）。
  ///
  /// 一轮最多写一次 ~200 KB；失败只记日志 —— 没基线不影响同步，只是下次冲突
  /// 退回「只能比现值」的旧口径。
  Future<void> _saveBaseline(
    Map<String, dynamic> map,
    String hash,
    SyncState state,
  ) async {
    try {
      await SyncBaselineStore.save(map, hash: hash, device: state.deviceId);
      KazumiLogger().i('Sync: 基线已更新（${SyncFingerprint.total(map)} 条）');
    } catch (e) {
      KazumiLogger().w('Sync: 保存基线失败（不影响同步）', error: e);
    }
  }

  /// 什么都没变时补一次基线。
  ///
  /// 升级到这一版之后，若第一次同步就是「已是最新」，不走推送也不走替换，
  /// 没这一步就永远不会有基线，下次一冲突还是只能比现值。
  Future<void> _ensureBaseline(
    Map<String, dynamic> map,
    String hash,
    SyncState state,
  ) async {
    if (await SyncBaselineStore.exists()) return;
    await _saveBaseline(map, hash, state);
  }

  // ------------------------------------------------------------ 三个动作

  /// 上传本地快照；被「空库闸门」拦下时返回失败说明。
  Future<SyncReport> _pushOrBlocked(
    webdav.Client client,
    _ImageSession images,
    Map<String, dynamic> map,
    String hash,
    SyncState state,
    RemoteMeta? meta,
  ) async {
    final blocked = _blockedByShrink(
      SyncFingerprint.total(map),
      meta?.total ?? 0,
    );
    if (blocked != null) {
      KazumiLogger().w('Sync: 已阻止上传 —— $blocked');
      return SyncReport(outcome: SyncOutcome.failed, message: blocked);
    }
    return _push(client, images, map, hash, state, meta);
  }

  /// 空库闸门：本地条数不到远端 40% 就拒绝上传。
  ///
  /// 挡的是唯一会造成**全网丢数据**的路径：Hive 损坏 / 目录被外部删除 →
  /// 本地变空 → 上传空库 → 云端跟着被清空。
  ///
  /// 用户 2026-12-05 定：这是偶发事件，**不做任何界面交互**，只报错。
  /// 真遇到合法的大批量删除（一次清掉一多半），把这一行改成 `return null` 即可。
  String? _blockedByShrink(int localTotal, int remoteTotal) {
    if (remoteTotal <= 0) return null;
    if (localTotal >= (remoteTotal * 0.4).ceil()) return null;
    return '本地只有 $localTotal 条，云端有 $remoteTotal 条，'
        '疑似本地数据异常，已阻止上传以免清空云端';
  }

  /// 上传：图片先落地 → 快照 → meta → 推进本机指纹。
  Future<SyncReport> _push(
    webdav.Client client,
    _ImageSession images,
    Map<String, dynamic> map,
    String hash,
    SyncState state,
    RemoteMeta? meta,
  ) async {
    var imagesUp = 0;
    try {
      imagesUp = await _pushImages(client, images, map);
    } catch (e) {
      // 连远端图片目录都问不出来（限流 / 断网）：这时候再 PUT 快照也是白撞，
      // 直接让这轮同步失败，等下次重试。
      if (e is SyncException) rethrow;
      // 单张图片失败不影响文本同步；下一轮再补。
      KazumiLogger().w('Sync: 上传图片整体失败，跳过', error: e);
    }

    // 图片先落地、再传引用它们的 JSON，远端不会出现「有记录没图」的中间态。
    await _upload(client, const JsonEncoder.withIndent('  ').convert(map));

    // meta **后写**：它是提交标记，指向的快照一定已经传完。
    final newMeta = RemoteMeta(
      version: (meta?.version ?? 0) + 1,
      hash: hash,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      device: state.deviceId,
      counts: SyncFingerprint.counts(map),
    );
    await _writeMeta(client, newMeta);

    // 只有上传成功才推进指纹；失败一律停在旧值，下次重传（幂等）。
    // 上传后本机内容与云端 meta 指向的是同一份，两边指纹都记这个值。
    await state.commit(
      localHash: hash,
      remoteHash: hash,
      localModules: SyncFingerprint.moduleHashes(map),
    );
    // 上传成功 = 两边都停在这份内容上，它就成了下次冲突时比对的基线。
    await _saveBaseline(map, hash, state);

    // 快照上传成功之后才清孤儿，否则可能删掉远端还被引用的图。
    try {
      await _pruneRemoteImages(client, images, map);
    } catch (e) {
      KazumiLogger().w('Sync: 清理远端孤儿图失败', error: e);
    }
    try {
      await BackupImages.pruneLocalOrphans(map);
    } catch (e) {
      KazumiLogger().w('Sync: 清理本地孤儿图失败', error: e);
    }

    final total = SyncFingerprint.total(map);
    return SyncReport(
      outcome: SyncOutcome.pushedOnly,
      records: total,
      remoteVersion: newMeta.version,
      imagesUp: imagesUp,
      message: _summary([
        '已上传 $total 条记录（云端 v${newMeta.version}）',
        if (imagesUp > 0) '新传 $imagesUp 张图片',
      ]),
    );
  }

  /// 整份替换：下载快照 → 补缺图并改写路径 → 清空重灌。
  Future<SyncReport> _replace(
    webdav.Client client,
    _ImageSession images,
    RemoteMeta meta,
    SyncState state, {
    Map<String, dynamic>? cachedRemote,
  }) async {
    final map = cachedRemote ??
        BackupService.parseMap(await _readSnapshot(client));

    var effective = meta;
    final actual = SyncFingerprint.hash(map);
    if (meta.hash.isNotEmpty && actual != meta.hash) {
      // 能解析但指纹对不上：多半是旧版客户端改过快照、meta 没跟着更新。
      // 以文件内容为准，顺手把 meta 修正，避免每次都判「云端变了」。
      KazumiLogger().w(
        'Sync: meta.hash=${meta.shortHash} 与实际快照 '
        '${actual.substring(0, 6)} 不一致，以实际内容为准',
      );
      effective = RemoteMeta(
        version: meta.version,
        hash: actual,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        device: meta.device,
        counts: SyncFingerprint.counts(map),
      );
      await _writeMeta(client, effective);
    }

    // 快照里的图片是本机绝对路径（另一台设备写的），必须先补图 + 改写，
    // 否则灌进来的路径全部指向不存在的盘符 —— 图就在本地也会断链。
    var mapping = const <String, String>{};
    try {
      mapping = await _pullImages(client, images, map);
    } catch (e) {
      // 远端图片目录读不出来就不知道缺哪些图：这时候替换，等于把另一台
      // 设备的绝对路径原样灌进来（图全断，且再也补不回来）。这次先失败。
      if (e is SyncException) rethrow;
      KazumiLogger().w('Sync: 拉取图片整体失败，跳过', error: e);
    }
    await BackupImages.rewritePaths(map, mapping: mapping);

    // 提醒的「今天弹过没」是本机状态，替换后按 id 回灌。
    final fired = <String, String>{
      for (final reminder in WidgetStore.instance.allReminders)
        if (reminder.lastFiredKey.isNotEmpty)
          reminder.id: reminder.lastFiredKey,
    };

    final records = await LibraryStore.instance.replaceAll(map);
    final widgets = map['widgets'];
    // 快照里没有 widgets 字段（很旧的备份）时不动本机小组件，
    // 免得「一份没有小组件的老备份」把本地的从夯到拉 / 盘点 / 提醒全清掉。
    final widgetCount = widgets is Map
        ? await WidgetStore.instance.replaceBackupMap(
            Map<String, dynamic>.from(widgets),
          )
        : 0;
    for (final entry in fired.entries) {
      await WidgetStore.instance.markReminderFired(entry.key, entry.value);
    }

    try {
      await BackupImages.pruneLocalOrphans(BackupService.buildMap());
    } catch (e) {
      KazumiLogger().w('Sync: 清理本地孤儿图失败', error: e);
    }

    // 记的必须是「本机现在真正是什么」。
    //
    // 整份替换之后，本机通过模型重建出的内容**未必**与远端文件逐字段相同
    // （模型会补默认值、丢空字段）。若把远端指纹当成本机指纹记下来，这台设备
    // 下次同步就会永远算作「本地有改动」，云端一改就升级成假冲突 —— 用户
    // 2026-12-05 在平板（拉完 559 条、什么都没改）上遇到的正是这个。
    final localAfter = BackupService.buildMap();
    final localHashAfter = SyncFingerprint.hash(localAfter);
    await state.commit(
      localHash: localHashAfter,
      remoteHash: effective.hash,
      localModules: SyncFingerprint.moduleHashes(localAfter),
    );
    // 基线记的同样是「本机现在真正是什么」，不是云端文件的指纹 —— 理由同上。
    await _saveBaseline(localAfter, localHashAfter, state);
    // 库被整个换掉了，页面手里的旧对象已经不存在。回首页这一步**交给页面**，
    // 放在结果弹窗关掉之后再做（见 [returnHome]）—— 否则 popUntil 会把刚
    // 弹出的结果框一起关掉，用户什么都看不到。

    return SyncReport(
      outcome: SyncOutcome.pulledOnly,
      replaced: true,
      records: records + widgetCount,
      imagesDown: mapping.length,
      message: _summary([
        '已从云端更新为 ${records + widgetCount} 条记录',
        if (mapping.isNotEmpty) '补下 ${mapping.length} 张图片',
      ]),
    );
  }

  /// 保护 2 的落地：有本地数据但没有同步记录 → 合并（并集），再视情况上传。
  Future<SyncReport> _mergeThenPush(
    webdav.Client client,
    _ImageSession images,
    RemoteMeta meta,
    SyncState state,
    Map<String, dynamic>? cachedRemote,
    bool pushAfterPull,
  ) async {
    final remoteMap =
        cachedRemote ?? BackupService.parseMap(await _readSnapshot(client));
    var mapping = const <String, String>{};
    try {
      mapping = await _pullImages(client, images, remoteMap);
    } catch (e) {
      if (e is SyncException) rethrow;
      KazumiLogger().w('Sync: 拉取图片整体失败，跳过', error: e);
    }
    final result = await BackupService.applyMap(remoteMap, mapping: mapping);

    if (!pushAfterPull) {
      // 启动只拉：合并完就够，指纹不前进 —— 下次手动同步还会走这条，
      // 直到真正上传成功为止（否则本地多出来的条目永远传不上去）。
      return SyncReport(
        outcome: SyncOutcome.merged,
        remoteChanged: result.changed,
        remoteSkipped: result.skipped,
        imagesDown: mapping.length,
        message: _summary([
          '本机还没有同步记录，已合并云端 ${result.changed} 条改动',
        ]),
      );
    }

    final localMap = BackupService.buildMap();
    final hash = SyncFingerprint.hash(localMap);
    final pushed = await _pushOrBlocked(
      client,
      images,
      localMap,
      hash,
      state,
      meta,
    );
    if (!pushed.isSuccess) return pushed;
    return SyncReport(
      outcome: SyncOutcome.merged,
      records: pushed.records,
      remoteChanged: result.changed,
      remoteSkipped: result.skipped,
      imagesUp: pushed.imagesUp,
      imagesDown: mapping.length,
      message: _summary([
        '已合并云端 ${result.changed} 条改动并上传本地全量',
        if (mapping.isNotEmpty) '补下 ${mapping.length} 张图片',
      ]),
    );
  }

  // -------------------------------------------------------------- 远端读写

  Future<RemoteMeta?> _readMeta(webdav.Client client) async {
    final text = await _tryRead(client, remoteMetaName);
    if (text == null || text.trim().isEmpty) return null;
    final meta = RemoteMeta.tryParse(text);
    if (meta == null) {
      KazumiLogger().w('Sync: meta 文件无法解析，按缺失处理');
    }
    return meta;
  }

  Future<void> _writeMeta(webdav.Client client, RemoteMeta meta) async {
    final directory = Directory(await AppPaths.supportPath());
    final tempFile = File('${directory.path}/kanfan-riji-meta-upload.json');
    await tempFile.writeAsString(meta.encode(), flush: true);
    try {
      await client.writeFromFile(tempFile.path, _p(remoteMetaName));
    } finally {
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {}
    }
  }

  Future<String?> _tryRead(webdav.Client client, String name) async {
    try {
      return _decode(await client.read(_p(name)));
    } catch (e) {
      // 「没有」返回 null；「问不出来」必须上抛，否则读不到 meta 会被当成
      // 云端为空，进而上传本地快照把云端盖掉。
      if (_isAbsent(e)) return null;
      throw SyncException('读取云端 $name 失败：${_friendly(e)}');
    }
  }

  Future<String> _readSnapshot(webdav.Client client) async {
    try {
      final text = _decodeSnapshot(await client.read(_p(remoteFileName)));
      if (text.trim().isEmpty) {
        throw const SyncException('云端快照是空的');
      }
      return text;
    } catch (e) {
      if (e is SyncException) rethrow;
      throw SyncException('读取云端快照失败：${_friendly(e)}');
    }
  }

  /// 上传快照（gzip 后的字节，**直接 PUT 到正式文件名**）。
  ///
  /// 两个决定：
  ///
  /// 1. **不再「先传 `.tmp` 再 MOVE」**。旧做法多花 2 个请求，而且一旦 MOVE 被拒
  ///    （限流最常卡在这一步），前面几百 KB 的上传全白费，云端还留一个 `.tmp`
  ///    垃圾 —— 用户 2026-12-05 截图里那个 `kanfan-riji-backup.json.tmp` 就是它。
  ///    完整性没有变差：`meta` 是**后写**的，其它设备读的仍是旧 meta 指向的旧快照；
  ///    真读到半截 JSON 会解析失败 → 同步中止，不会灌进库。
  /// 2. **不再落地成本地临时文件**。`client.write` 直接接受字节，原来那个
  ///    `kanfan-riji-upload.json` 只是把同一份内容先写盘再读出来，纯属多余；
  ///    而且那一步在 Android 上还要过一次存储权限。
  Future<void> _upload(webdav.Client client, String content) async {
    await client.write(_p(remoteFileName), _encodeSnapshot(content));
  }

  // ---------------------------------------------------------------- 图片

  /// 拉取远端数据引用、本机缺失的图片，落盘后返回 `文件名 → 本机路径`。
  Future<Map<String, String>> _pullImages(
    webdav.Client client,
    _ImageSession session,
    Map<String, dynamic> remoteMap,
  ) async {
    final names = BackupImages.packableNames(remoteMap);
    if (names.isEmpty) return const <String, String>{};
    final missing = [
      for (final name in names)
        if (CoverPaths.resolve(name) == null) name,
    ];
    if (missing.isEmpty) return const <String, String>{};

    // 先看远端到底有哪些，避免每张缺失图都发一次注定 404 的请求。
    final remoteNames = await session.names();
    if (remoteNames.isEmpty) return const <String, String>{};

    final files = <String, List<int>>{};
    for (final name in missing) {
      if (!remoteNames.contains(name)) continue;
      try {
        final bytes = await client.read(_p('$remoteImagesDir/$name'));
        if (bytes.isNotEmpty) files[name] = bytes;
      } catch (e) {
        // 单张图确实不在了（404）→ 跳过，不影响别的图。
        // 限流 / 认证 / 超时 → **立刻中止整轮**：继续逐张撞下去，
        // 每张图又是 2 个注定失败的请求，等于自己把封锁续命。
        if (_isAbsent(e)) {
          KazumiLogger().w('Sync: 远端已无此图 $name');
          continue;
        }
        throw SyncException('下载图片失败：${_friendly(e)}');
      }
    }
    if (files.isEmpty) return const <String, String>{};
    return BackupImages.restoreEntries(files);
  }

  /// 上传本机有、远端没有的图片，返回上传张数。
  ///
  /// 同名直接跳过 —— 日记图文件名是 `diary_<微秒时间戳>_<序号>.<ext>`，
  /// 天然唯一且不可变，所以「远端有这个名字」就等于「内容一样」。
  Future<int> _pushImages(
    webdav.Client client,
    _ImageSession session,
    Map<String, dynamic> map,
  ) async {
    final files = await BackupImages.collectFiles(map, includeCache: false);
    if (files.isEmpty) return 0;
    final remoteNames = await session.names();
    var dirReady = remoteNames.isNotEmpty;
    var uploaded = 0;
    for (final item in files) {
      if (remoteNames.contains(item.name)) continue;
      try {
        if (!dirReady) {
          // 目录已存在时 mkdir 返回 405，客户端自己当成功处理。
          await client.mkdir(_p(remoteImagesDir));
          dirReady = true;
        }
        await client.writeFromFile(
          item.file.path,
          _p('$remoteImagesDir/${item.name}'),
        );
        session.remember(item.name);
        uploaded++;
      } catch (e) {
        // 同下载：服务端让你别来了就必须停，不能一张一张接着撞。
        if (_isRateLimited(e) || !_isAbsent(e)) {
          throw SyncException('上传图片失败：${_friendly(e)}');
        }
        KazumiLogger().w('Sync: 上传图片失败 ${item.name}', error: e);
      }
    }
    return uploaded;
  }

  /// 删掉远端「已经没有任何记录引用」的日记配图。
  ///
  /// 远端图片原本只增不删：删日记、删配图、换图都会留下孤儿，目录单调变长，
  /// 每次同步的 `readDir` 响应跟着变大。这里在**快照上传成功之后**清一次。
  ///
  /// 只删 `diary_` 前缀 —— 封面缓存本来就不上传，绝不动别的文件。
  /// DELETE 只有请求头，不产生上传流量。
  Future<int> _pruneRemoteImages(
    webdav.Client client,
    _ImageSession session,
    Map<String, dynamic> map,
  ) async {
    final referenced = <String>{
      for (final name in BackupImages.packableNames(map))
        if (name.startsWith('diary_')) name,
    };
    // 安全线：算不出引用就一张都不删。
    if (referenced.isEmpty) return 0;
    final remoteNames = await session.names();
    if (remoteNames.isEmpty) return 0;

    var removed = 0;
    for (final name in remoteNames.toList()) {
      if (!name.startsWith('diary_')) continue;
      if (referenced.contains(name)) continue;
      try {
        await client.remove(_p('$remoteImagesDir/$name'));
        session.forget(name);
        removed++;
      } catch (e) {
        // 被限流就停手：孤儿图下次再清，不值得为它把封锁续命。
        if (_isRateLimited(e)) {
          KazumiLogger().w('Sync: 清理孤儿图途中被限流，本轮停止清理');
          break;
        }
        KazumiLogger().w('Sync: 删除远端孤儿图失败 $name', error: e);
      }
    }
    if (removed > 0) {
      KazumiLogger().i('Sync: 已清理 $removed 张远端孤儿图');
    }
    return removed;
  }

  /// 远端 `kanfan-riji-images/` 里已有的文件名。目录不存在时返回空集。
  Future<Set<String>> _remoteImageNames(webdav.Client client) async {
    try {
      final entries = await client.readDir(_p(remoteImagesDir));
      return {
        for (final entry in entries)
          if (entry.isDir != true && (entry.name ?? '').isNotEmpty)
            entry.name!,
      };
    } catch (e) {
      // 404（目录还没建）是正常情况，按「远端没有图」处理。
      if (_isAbsent(e)) {
        KazumiLogger().i('Sync: 远端图片目录不存在，按空目录处理');
        return <String>{};
      }
      // 读不出来 ≠ 没有图：当成空目录的话，上传端会以为远端一张都没有而全量
      // 重传（烧流量），下载端则会跳过所有图片（图全断）。直接上抛。
      throw SyncException('读取云端图片目录失败：${_friendly(e)}');
    }
  }

  // ---------------------------------------------------------------- 杂项

  /// 整份替换之后回首页，避免页面手里握着已经被换掉的旧对象。
  ///
  /// 由**页面**在结果弹窗关掉之后调用（`SyncReport.replaced` 为真时），
  /// 不放在替换流程里 —— 那样会和新弹出的结果框抢同一帧。
  ///
  /// 只做「弹到第一个路由」，不跳具体页面：tab 外壳会留下来，里面的列表
  /// 通过 store 的 notifyListeners 自己刷新。
  void returnHome() {
    if (_silent) return;
    try {
      final navigator = rootNavigatorKey.currentState;
      if (navigator == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          if (navigator.canPop()) {
            navigator.popUntil((route) => route.isFirst);
          }
        } catch (e) {
          KazumiLogger().w('Sync: 替换后回首页失败', error: e);
        }
      });
    } catch (e) {
      KazumiLogger().w('Sync: 替换后回首页失败', error: e);
    }
  }

  String _summary(List<String> parts) {
    if (parts.isEmpty) return '同步完成';
    return parts.join('，');
  }

  /// 快照文本 → gzip 字节。无损，解压后与原文逐字节相同。
  Uint8List _encodeSnapshot(String text) =>
      Uint8List.fromList(gzip.encode(utf8.encode(text)));

  /// 快照字节 → 文本。
  ///
  /// 先看魔数 `1f 8b` 判 gzip，不是就按裸 JSON 读。这条回退不是为兼容老版本
  /// （远端已清空），而是**护栏**：万一某次上传是人工塞的明文、或换了别的客户端
  /// 写的文件，不至于被判成「云端损坏」而中止。
  ///
  /// gzip 自带 CRC32，截断/传错会在这里抛错 → 上层中止同步，不会把半截数据灌进库。
  String _decodeSnapshot(List<int> bytes) {
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      return utf8.decode(gzip.decode(bytes));
    }
    return utf8.decode(bytes);
  }

  String _decode(dynamic bytes) {
    if (bytes is String) return bytes;
    if (bytes is List<int>) return utf8.decode(bytes);
    throw const SyncException('远端文件内容无法解析');
  }

  String _short(Object error) {
    final text = error.toString();
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }
}

/// 一次同步里的远端图片清单缓存。
///
/// 原来拉取、上传各列一次目录（两次 `readDir`），图多的库上这份 PROPFIND
/// 响应会越来越长；缓存之后一次同步最多只列一次，上传过程中新传的文件
/// 直接记到缓存里。
class _ImageSession {
  _ImageSession(this.owner, this.client);

  final KanfanSync owner;
  final webdav.Client client;

  Set<String>? _names;

  Future<Set<String>> names() async =>
      _names ??= await owner._remoteImageNames(client);

  void remember(String name) => _names?.add(name);

  void forget(String name) => _names?.remove(name);
}

class SyncException implements Exception {
  const SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}
