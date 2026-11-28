import 'dart:convert';
import 'dart:io';
import 'package:acg_diary/services/storage/app_paths.dart';

import 'package:acg_diary/services/library/backup_images.dart';
import 'package:acg_diary/services/library/backup_service.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

enum SyncOutcome { failed, notConfigured, pulledOnly, pushedOnly, merged }

class SyncReport {
  const SyncReport({
    required this.outcome,
    this.remoteChanged = 0,
    this.remoteSkipped = 0,
    this.imagesUp = 0,
    this.imagesDown = 0,
    this.message = '',
  });

  final SyncOutcome outcome;
  final int remoteChanged;
  final int remoteSkipped;
  final int imagesUp;
  final int imagesDown;
  final String message;

  bool get isSuccess =>
      outcome == SyncOutcome.merged ||
      outcome == SyncOutcome.pulledOnly ||
      outcome == SyncOutcome.pushedOnly;
}

/// 简化版 WebDAV 全量同步。
///
/// 档案 + 日记打包成一个 JSON，按每条记录的 `updatedAt` 合并（后修改胜出）；
/// 上传走「临时文件 + rename」原子提交，中途失败不会留下半个文件。
///
/// 图片（日记配图、小组件自选图）走**按文件名的增量同步**：远端
/// `kanfan-riji-images/<文件名>`，只传远端没有的、只拉本地没有的。
/// 网络封面缓存（`cover_*`）不参与同步 —— 那是可重下的缓存，换机重新抓，
/// 不拿它占服务器空间和每次同步的时间。
class KanfanSync {
  KanfanSync._();

  static final KanfanSync instance = KanfanSync._();

  static const remoteFileName = 'kanfan-riji-backup.json';
  static const remoteTempName = 'kanfan-riji-backup.json.tmp';

  /// 远端图片目录，与备份 JSON 同级。
  static const remoteImagesDir = 'kanfan-riji-images';

  webdav.Client? _client;
  String? _baseUrl;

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
    _client = client;
    _baseUrl = url;
    return client;
  }

  Future<void> _prepare() async {
    final client = _client ?? _buildClient();
    try {
      await client.ping();
    } catch (e) {
      _client = null;
      throw SyncException('连接 WebDAV 失败：${_short(e)}');
    }
  }

  /// 设置页「测试连接」。
  Future<void> testConnection() async {
    final client = _buildClient();
    try {
      await client.ping();
    } catch (e) {
      _client = null;
      throw SyncException('连接失败：${_short(e)}');
    }
    _client = client;
  }

  /// 启动时自动拉取（仅当已配置且开启自动同步）。
  Future<SyncReport> syncOnStartup() async {
    if (!isConfigured) {
      return const SyncReport(outcome: SyncOutcome.notConfigured);
    }
    if (!GStorage.getSetting(AppSettings.webdavAutoSync)) {
      return const SyncReport(outcome: SyncOutcome.notConfigured);
    }
    return syncNow(pushAfterPull: false);
  }

  /// 手动同步：拉取 → 合并 → 上传合并结果（含图片增量）。
  Future<SyncReport> syncNow({bool pushAfterPull = true}) async {
    if (!isConfigured) {
      return const SyncReport(
        outcome: SyncOutcome.notConfigured,
        message: '还没有配置 WebDAV',
      );
    }
    try {
      await _prepare();
      final client = _client!;
      String? remoteText;
      try {
        final bytes = await client.read(remoteFileName);
        remoteText = _decode(bytes);
      } catch (e) {
        // 远端还没有备份文件是正常情况。
        KazumiLogger().i('Sync: 远端没有备份或读取失败，按首次上传处理：$e');
      }

      var changed = 0;
      var skipped = 0;
      var imagesDown = 0;
      if (remoteText != null && remoteText.trim().isNotEmpty) {
        final remoteMap = BackupService.parseMap(remoteText);
        // 先把远端数据引用、本地又缺的图拉下来，合并时才能改写成本机路径。
        var mapping = const <String, String>{};
        try {
          mapping = await _pullImages(client, remoteMap);
        } catch (e) {
          // 图片同步失败不影响文本同步。
          KazumiLogger().w('Sync: 拉取图片整体失败，跳过', error: e);
        }
        imagesDown = mapping.length;
        final result = await BackupService.applyMap(remoteMap, mapping: mapping);
        changed = result.changed;
        skipped = result.skipped;
      }

      var imagesUp = 0;
      if (pushAfterPull) {
        final map = BackupService.buildMap();
        try {
          imagesUp = await _pushImages(client, map);
        } catch (e) {
          KazumiLogger().w('Sync: 上传图片整体失败，跳过', error: e);
        }
        // 图片先落地，再传引用它们的 JSON，远端不会出现「有记录没图」的中间态。
        await _upload(
          client,
          const JsonEncoder.withIndent('  ').convert(map),
        );
      }
      await GStorage.putSetting(
        AppSettings.webdavLastSyncAt,
        DateTime.now().millisecondsSinceEpoch,
      );
      KazumiLogger().i(
        'Sync: 同步完成，合并 $changed 条，跳过 $skipped 条，'
        '上传 $imagesUp 张图，下载 $imagesDown 张图',
      );
      return SyncReport(
        outcome: SyncOutcome.merged,
        remoteChanged: changed,
        remoteSkipped: skipped,
        imagesUp: imagesUp,
        imagesDown: imagesDown,
        message: _summary(
          changed: changed,
          skipped: skipped,
          up: imagesUp,
          down: imagesDown,
        ),
      );
    } catch (e) {
      KazumiLogger().e('Sync: 同步失败', error: e);
      return SyncReport(
        outcome: SyncOutcome.failed,
        message: e is SyncException ? e.message : _short(e),
      );
    }
  }

  String _summary({
    required int changed,
    required int skipped,
    required int up,
    required int down,
  }) {
    final parts = <String>[
      if (changed > 0) '合并 $changed 条',
      if (skipped > 0) '跳过 $skipped 条旧记录',
      if (up > 0) '上传 $up 张图片',
      if (down > 0) '下载 $down 张图片',
    ];
    if (parts.isEmpty) return '已是最新，没有需要同步的改动';
    return '同步完成：${parts.join('，')}';
  }

  /// 远端 `kanfan-riji-images/` 里已有的文件名。目录不存在时返回空集。
  Future<Set<String>> _remoteImageNames(webdav.Client client) async {
    try {
      final entries = await client.readDir(remoteImagesDir);
      return {
        for (final entry in entries)
          if (entry.isDir != true && (entry.name ?? '').isNotEmpty)
            entry.name!,
      };
    } catch (e) {
      // 404（目录还没建）是正常情况，按「远端没有图」处理。
      KazumiLogger().i('Sync: 远端图片目录不可读，按空目录处理：$e');
      return <String>{};
    }
  }

  /// 拉取远端数据引用、本机缺失的图片，落盘后返回 `文件名 → 本机路径`。
  Future<Map<String, String>> _pullImages(
    webdav.Client client,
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
    final remoteNames = await _remoteImageNames(client);
    if (remoteNames.isEmpty) return const <String, String>{};

    final files = <String, List<int>>{};
    for (final name in missing) {
      if (!remoteNames.contains(name)) continue;
      try {
        final bytes = await client.read('$remoteImagesDir/$name');
        if (bytes.isNotEmpty) files[name] = bytes;
      } catch (e) {
        KazumiLogger().w('Sync: 下载图片失败 $name', error: e);
      }
    }
    if (files.isEmpty) return const <String, String>{};
    return BackupImages.restoreEntries(files);
  }

  /// 上传本机有、远端没有的图片，返回上传张数。
  Future<int> _pushImages(
    webdav.Client client,
    Map<String, dynamic> map,
  ) async {
    final files = await BackupImages.collectFiles(map, includeCache: false);
    if (files.isEmpty) return 0;
    final remoteNames = await _remoteImageNames(client);
    var dirReady = remoteNames.isNotEmpty;
    var uploaded = 0;
    for (final item in files) {
      if (remoteNames.contains(item.name)) continue;
      try {
        if (!dirReady) {
          // 目录已存在时 mkdir 返回 405，客户端自己当成功处理。
          await client.mkdir(remoteImagesDir);
          dirReady = true;
        }
        await client.writeFromFile(
          item.file.path,
          '$remoteImagesDir/${item.name}',
        );
        uploaded++;
      } catch (e) {
        KazumiLogger().w('Sync: 上传图片失败 ${item.name}', error: e);
      }
    }
    return uploaded;
  }

  Future<void> _upload(webdav.Client client, String content) async {
    final directory = Directory(await AppPaths.supportPath());
    final tempFile = File('${directory.path}/kanfan-riji-upload.json');
    await tempFile.writeAsString(content, flush: true);
    try {
      // 1. 先传临时文件
      await client.writeFromFile(tempFile.path, remoteTempName);
      // 2. 再原子替换
      try {
        await client.rename(remoteTempName, remoteFileName, true);
      } catch (_) {
        try {
          await client.remove(remoteFileName);
        } catch (_) {}
        await client.rename(remoteTempName, remoteFileName, true);
      }
    } finally {
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {}
    }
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

class SyncException implements Exception {
  const SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}
