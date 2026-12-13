import 'dart:convert';
import 'dart:io';

import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';

/// 上次同步成功时，本机内容的压缩快照（基线）。
///
/// 为什么需要它：`SyncState` 只存了哈希，只能回答「变了没」，回答不了
/// 「哪一条、哪个字段、从什么变成什么」—— 所以冲突时只能干巴巴地报个条数。
/// 要在冲突那一刻说清「本机哪些改动还没上传」，就必须留一份**内容**。
///
/// 代价是可控的：只装文本（与上传的 WebDAV 快照同一份内容，不含图片），
/// gzip 后 150～250 KB；只在真的同步成功（快照有推进）之后写一次；
/// 只留在本机，不参与导出、备份和同步。
class SyncBaseline {
  const SyncBaseline({
    required this.at,
    required this.hash,
    required this.device,
    required this.map,
  });

  /// 基线生成的时刻（本机时间），也就是「上次同步成功」的时刻。
  final int at;

  /// 这份内容的指纹，用来和 `SyncState.lastLocalHash` 对上号。
  final String hash;

  /// 生成基线的设备。
  final String device;

  /// 基线内容，格式与 WebDAV 快照完全一致（`BackupService.buildMap()`）。
  final Map<String, dynamic> map;
}

/// 基线的落盘、读取与清理。
///
/// 单独一个 `.json.gz`，不进 Hive：它不属于用户数据，删全部数据时跟着
/// `AppDataReset` 一起没，也不需要备份 —— 换台设备自然会生成它自己的基线。
class SyncBaselineStore {
  SyncBaselineStore._();

  static const fileName = 'sync_baseline.json.gz';

  /// 结构版本。改字段就 +1，读到不认识的版本直接当「没有基线」，
  /// 免得拿旧格式去比出新格式的假差异。
  static const version = 2;

  static Future<File> _file() async =>
      File('${await AppPaths.supportPath()}${Platform.pathSeparator}$fileName');

  static Future<bool> exists() async {
    try {
      return await (await _file()).exists();
    } catch (_) {
      return false;
    }
  }

  /// 把「这次同步成功后本机的内容」存成基线。
  ///
  /// 直接写正式文件（跟上传快照一个思路）：先写 `.tmp` 再改名在多一层 IO 的
  /// 同时并不更安全 —— gzip 自带 CRC32，截断或写坏的文件在 [load] 里会被
  /// 拒绝，最坏结果只是「这次没基线」，不会比旧基线更糟。
  static Future<void> save(
    Map<String, dynamic> map, {
    required String hash,
    required String device,
  }) async {
    final file = await _file();
    final payload = jsonEncode({
      'version': version,
      'at': DateTime.now().millisecondsSinceEpoch,
      'hash': hash,
      'device': device,
      'map': map,
    });
    // 紧凑 JSON 比带缩进的好压得多（上是同一份数据，体积差 20～30%）。
    final bytes = gzip.encode(utf8.encode(payload));
    await file.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  /// 读基线。文件不存在、版本不认识、内容坏掉一律返回 null —— 调用方据此
  /// 退回「只能看本机现值 vs 云端现值」的旧口径，绝不因此让同步失败。
  static Future<SyncBaseline?> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      final raw = jsonDecode(utf8.decode(gzip.decode(bytes)));
      if (raw is! Map) return null;
      if (raw['version'] != version) {
        KazumiLogger().w('Sync: 基线版本 ${raw['version']} 不认识，按无基线处理');
        return null;
      }
      final map = raw['map'];
      if (map is! Map) return null;
      return SyncBaseline(
        at: raw['at'] is num ? (raw['at'] as num).toInt() : 0,
        hash: '${raw['hash'] ?? ''}',
        device: '${raw['device'] ?? ''}',
        map: Map<String, dynamic>.from(map),
      );
    } catch (e) {
      // 坏文件不等于同步出错：下次同步成功会把它整个重写。
      KazumiLogger().w('Sync: 读取基线失败，按无基线处理', error: e);
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (e) {
      KazumiLogger().w('Sync: 删除基线失败', error: e);
    }
  }
}
