import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';

import 'package:acg_diary/services/library/backup_images.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/logging/logger.dart';

/// 全量备份编排：档案 / 日记 / 计划表 / 小组件（+ 图片）。
///
/// 本地导出导入和 WebDAV 同步共用这一套，保证两边字段一致。
///
/// 几条出口：
/// - [buildMap] / [exportJson]：只有数据，几 MB，WebDAV 同步的文本载体；
/// - [exportZip]：数据 + 图片，zip 打包，图片按原始字节存，不膨胀；
///   [exportZip] 的 `includeCache` 决定是否连 `cover_` 网络封面缓存一起带；
/// - [importFile]：`.zip` 和旧的 `.json` 都能读；
/// - [parseMap] / [applyMap]：给同步用，先拆开看远端引用了哪些图，
///   把图拉下来再合并数据。
class BackupService {
  BackupService._();

  /// 构建完整备份数据（不含图片）。
  static Map<String, dynamic> buildMap() {
    final map = LibraryStore.instance.exportMap();
    map['widgets'] = WidgetStore.instance.exportBackupMap();
    return map;
  }

  /// 导出 JSON 文本（只有数据）。WebDAV 同步的远端文件就是这个格式。
  static Future<String> exportJson() async =>
      const JsonEncoder.withIndent('  ').convert(buildMap());

  /// 把备份文本解析成 map，格式不对直接抛 [FormatException]。
  static Map<String, dynamic> parseMap(String text) => _decode(text);

  /// 还原图片（可选）后把备份 map 合并进本地，返回 (变更, 跳过, 还原图片数)。
  ///
  /// 同步先自己把远端引用的图片拉下来拿到 `mapping`，再走这里合并，
  /// 这样数据里的路径能指向刚下载的文件。
  static Future<({int changed, int skipped, int images})> applyMap(
    Map<String, dynamic> map, {
    Map<String, String> mapping = const <String, String>{},
  }) =>
      _merge(map, mapping);

  /// 导出「数据 + 图片」到 zip。
  ///
  /// 结构：`data.json` + `images/<文件名>`。用 [ZipFileEncoder] 边写边落盘，
  /// 不会把几百 MB 全塞进内存；图片用 store（不压缩）—— jpg / png 再压也
  /// 省不了多少，反而慢。
  ///
  /// [includeCache] 为 true 时把 `cover_*` 网络封面缓存也打进去（换机不用
  /// 重新下载封面）；默认 false，只带用户自己加的图。
  static Future<({File file, int images})> exportZip({
    required String targetPath,
    bool includeCache = false,
  }) async {
    final map = buildMap();
    final images = await BackupImages.collectFiles(
      map,
      includeCache: includeCache,
    );
    final encoder = ZipFileEncoder();
    try {
      // data.json 用默认压缩（文本能压掉八九成），图片走 store 不压。
      encoder.create(targetPath);
      encoder.addArchiveFile(
        ArchiveFile.bytes(
          BackupImages.zipDataEntry,
          utf8.encode(const JsonEncoder.withIndent('  ').convert(map)),
        ),
      );
      for (final item in images) {
        await encoder.addFile(
          item.file,
          '${BackupImages.zipImagesPrefix}${item.name}',
          ZipFileEncoder.store,
        );
      }
    } finally {
      await encoder.close();
    }
    return (file: File(targetPath), images: images.length);
  }

  /// 导入任意备份文件：按扩展名分流。
  ///
  /// 返回 (变更条数, 跳过条数, 还原图片数)。
  static Future<({int changed, int skipped, int images})> importFile(
    String path,
  ) async {
    if (path.toLowerCase().endsWith('.zip')) return _importZip(path);
    final file = File(path);
    return importJsonText(await file.readAsString());
  }

  /// 导入旧 JSON 文本（`images` 字段是 base64）。
  static Future<({int changed, int skipped, int images})> importJsonText(
    String text,
  ) async {
    final map = _decode(text);
    // 先还原图片并拿到「文件名 → 本机路径」，再改写数据里的路径。
    final mapping = await BackupImages.restore(map);
    return _merge(map, mapping);
  }

  static Future<({int changed, int skipped, int images})> _importZip(
    String path,
  ) async {
    final input = InputFileStream(path);
    String? dataText;
    final files = <String, List<int>>{};
    try {
      final archive = ZipDecoder().decodeStream(input);
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        if (entry.name == BackupImages.zipDataEntry) {
          dataText = utf8.decode(entry.content, allowMalformed: true);
          continue;
        }
        if (!entry.name.startsWith(BackupImages.zipImagesPrefix)) continue;
        final name = entry.name.substring(BackupImages.zipImagesPrefix.length);
        if (name.isEmpty) continue;
        files[name] = entry.content;
      }
    } finally {
      await input.close();
    }
    if (dataText == null) {
      throw const FormatException('压缩包里没有 data.json');
    }
    final map = _decode(dataText);
    final mapping = await BackupImages.restoreEntries(files);
    return _merge(map, mapping);
  }

  static Map<String, dynamic> _decode(String text) {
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
    return map;
  }

  static Future<({int changed, int skipped, int images})> _merge(
    Map<String, dynamic> map,
    Map<String, String> mapping,
  ) async {
    await BackupImages.rewritePaths(map, mapping: mapping);

    final result = await LibraryStore.instance.mergeJson(map);
    final widgetChanged = await WidgetStore.instance.mergeBackupMap(
      map['widgets'] is Map
          ? Map<String, dynamic>.from(map['widgets'] as Map)
          : const {},
    );
    KazumiLogger().i(
      'Backup: 合并 ${result.changed} 条档案数据 + $widgetChanged 条小组件，'
      '还原 ${mapping.length} 张图片',
    );
    return (
      changed: result.changed + widgetChanged,
      skipped: result.skipped,
      images: mapping.length,
    );
  }
}
