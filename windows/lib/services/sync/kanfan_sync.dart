import 'dart:convert';
import 'dart:io';
import 'package:acg_diary/services/storage/app_paths.dart';

import 'package:acg_diary/services/library/backup_service.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

enum SyncOutcome { failed, notConfigured, pulledOnly, pushedOnly, merged }

class SyncReport {
  const SyncReport({
    required this.outcome,
    this.remoteChanged = 0,
    this.remoteSkipped = 0,
    this.message = '',
  });

  final SyncOutcome outcome;
  final int remoteChanged;
  final int remoteSkipped;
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
class KanfanSync {
  KanfanSync._();

  static final KanfanSync instance = KanfanSync._();

  static const remoteFileName = 'kanfan-riji-backup.json';
  static const remoteTempName = 'kanfan-riji-backup.json.tmp';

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

  /// 手动同步：拉取 → 合并 → 上传合并结果。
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
      if (remoteText != null && remoteText.trim().isNotEmpty) {
        final result = await BackupService.importJsonText(remoteText);
        changed = result.changed;
        skipped = result.skipped;
      }

      if (pushAfterPull) {
        await _upload(client, await BackupService.exportJson(includeImageCache: false));
      }
      await GStorage.putSetting(
        AppSettings.webdavLastSyncAt,
        DateTime.now().millisecondsSinceEpoch,
      );
      KazumiLogger()
          .i('Sync: 同步完成，合并 $changed 条，跳过 $skipped 条');
      return SyncReport(
        outcome: SyncOutcome.merged,
        remoteChanged: changed,
        remoteSkipped: skipped,
      );
    } catch (e) {
      KazumiLogger().e('Sync: 同步失败', error: e);
      return SyncReport(
        outcome: SyncOutcome.failed,
        message: e is SyncException ? e.message : _short(e),
      );
    }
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
