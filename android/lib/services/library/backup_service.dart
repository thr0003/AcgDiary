import 'dart:convert';

import 'package:acg_diary/services/library/backup_images.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/logging/logger.dart';

/// 全量备份编排：档案 / 日记 / 计划表 / 小组件 + 图片。
///
/// 本地导出导入和 WebDAV 同步共用这一套，保证两边字段一致。
class BackupService {
  BackupService._();

  /// 构建完整备份数据。
  ///
  /// [includeImageCache] 默认 false：只打用户自己加的图（日记配图、小组件本地图）；
  /// 网络封面缓存不带，导入后打开页面按 URL 重新抓。true 时连缓存一起打。
  static Map<String, dynamic> buildMap({required bool includeImageCache}) {
    final map = LibraryStore.instance.exportMap();
    map['widgets'] = WidgetStore.instance.exportBackupMap();
    return map;
  }

  /// 导出 JSON 文本（图片 base64 内嵌）。
  static Future<String> exportJson({required bool includeImageCache}) async {
    final map = buildMap(includeImageCache: includeImageCache);
    final images = await BackupImages.pack(map, includeCache: includeImageCache);
    if (images.isNotEmpty) map[BackupImages.imagesKey] = images;
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// 导入：还原图片（并改写数据里的路径）→ 合并档案/日记/计划/小组件。
  /// 返回 (变更条数, 跳过条数, 还原图片数)。
  static Future<({int changed, int skipped, int images})> importJsonText(
    String text,
  ) async {
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const FormatException('不是有效的看番日记备份文件');
    }
    final map = Map<String, dynamic>.from(decoded);
    final format = map['format'];
    if (format != null && format != LibraryStore.backupFormat) {
      throw FormatException('文件格式不是 ${LibraryStore.backupFormat}');
    }
    if (map['anime'] is! List &&
        map['diaries'] is! List &&
        map['widgets'] is! Map &&
        map['plans'] is! List) {
      throw const FormatException('文件里没有 anime / diaries / widgets 字段');
    }

    // 先还原图片并改写路径，再合并各 store。
    final images = await BackupImages.restore(map);
    await BackupImages.rewritePaths(map);

    final result = await LibraryStore.instance.mergeJson(map);
    final widgetChanged = await WidgetStore.instance.mergeBackupMap(
      map['widgets'] is Map
          ? Map<String, dynamic>.from(map['widgets'] as Map)
          : const {},
    );
    KazumiLogger().i(
      'Backup: 合并 ${result.changed} 条档案数据 + $widgetChanged 条小组件，还原 $images 张图片',
    );
    return (
      changed: result.changed + widgetChanged,
      skipped: result.skipped,
      images: images,
    );
  }
}
