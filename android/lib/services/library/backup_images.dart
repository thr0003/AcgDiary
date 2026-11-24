import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';

/// 备份里的图片打包：默认只带「用户自己加的图」，网络封面缓存另算。
///
/// 用户自己加的图两类：
/// - 日记正文配图（`diary_images/`）；
/// - 小组件里本地选的图（TierItem.kind == local，文件名 local_ 前缀）。
///
/// 网络封面缓存（`tier_* / award_* / cover_*`）默认不带：导入后打开相应页面
/// 会按 imageUrl/coverUrl 重新抓。只有「连图片缓存导出」才一并打进包。
///
/// 打包格式：JSON 里的 `images` 字段是 `文件名 → base64`，导入时按文件名还原到
/// 应用私有目录（diary_images / widget_covers），数据里的路径保持文件名不变即可。
class BackupImages {
  BackupImages._();

  static const String imagesKey = 'images';

  /// 判断一个路径是不是需要打包的本地图片。
  /// [includeCache] 为 true 时，网络封面缓存也一并打。
  static bool isPackable(String path, {required bool includeCache}) {
    if (path.trim().isEmpty) return false;
    final name = p.basename(path).toLowerCase();
    // 用户自己加的图：always 打包。
    if (name.startsWith('diary_') || name.startsWith('local_')) return true;
    // 网络封面缓存：只在「连图片缓存导出」时打包。
    if (includeCache &&
        (name.startsWith('tier_') ||
            name.startsWith('award_') ||
            name.startsWith('cover_'))) {
      return true;
    }
    return false;
  }

  /// 收集项目数据里所有图片路径（日记配图、档案封面、小组件封面）。
  /// 返回去重后的可打包路径列表。
  static List<String> collectPaths(
    Map<String, dynamic> data, {
    required bool includeCache,
  }) {
    final found = <String>{};

    void addIfPackable(String? path) {
      if (path == null) return;
      if (isPackable(path, includeCache: includeCache)) found.add(path);
    }

    final animeRaw = data['anime'];
    if (animeRaw is List) {
      for (final item in animeRaw) {
        if (item is! Map) continue;
        addIfPackable('${item['coverLocalPath'] ?? ''}');
      }
    }
    final diaryRaw = data['diaries'];
    if (diaryRaw is List) {
      for (final item in diaryRaw) {
        if (item is! Map) continue;
        final images = item['images'];
        if (images is List) {
          for (final image in images) {
            addIfPackable('$image');
          }
        }
      }
    }
    final widgets = data['widgets'];
    if (widgets is Map) {
      final tiers = widgets['tierLists'];
      if (tiers is List) {
        for (final project in tiers) {
          if (project is! Map) continue;
          for (final group in _asMaps(project['tiers'])) {
            for (final item in _asMaps(group['items'])) {
              addIfPackable('${item['imagePath'] ?? ''}');
            }
          }
          for (final item in _asMaps(project['pool'])) {
            addIfPackable('${item['imagePath'] ?? ''}');
          }
        }
      }
      final awards = widgets['awardProjects'];
      if (awards is List) {
        for (final project in awards) {
          if (project is! Map) continue;
          for (final item in _asMaps(project['awards'])) {
            addIfPackable('${item['coverPath'] ?? ''}');
          }
        }
      }
    }
    return found.toList();
  }

  static List<Map<String, dynamic>> _asMaps(Object? raw) => raw is List
      ? raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList()
      : const [];

  /// 把图片打包成 `文件名 → base64`。只有真实存在的本地文件才打进去。
  static Future<Map<String, String>> pack(
    Map<String, dynamic> data, {
    required bool includeCache,
  }) async {
    final result = <String, String>{};
    for (final path in collectPaths(data, includeCache: includeCache)) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        result[p.basename(path)] = base64Encode(bytes);
      } catch (e) {
        KazumiLogger().w('BackupImages: 打包图片失败 $path', error: e);
      }
    }
    return result;
  }

  /// 导入：把 base64 图片还原到对应的私有目录，返回还原张数。
  ///
  /// 按文件名前缀决定落点：diary_ → diary_images/，其余 → widget_covers/。
  /// 数据里图片路径只取文件名，页面显示时按文件名去私有目录读，
  /// 见 [_resolveLocalPath]——所以这里必须把文件放到固定目录。
  static Future<int> restore(Map<String, dynamic> data) async {
    final raw = data[imagesKey];
    if (raw is! Map) return 0;
    final support = await AppPaths.supportPath();
    final diaryDir = Directory('$support${Platform.pathSeparator}diary_images');
    final widgetDir = Directory('$support${Platform.pathSeparator}widget_covers');
    await diaryDir.create(recursive: true);
    await widgetDir.create(recursive: true);

    var restored = 0;
    for (final entry in raw.entries) {
      final name = '${entry.key}';
      if (name.isEmpty || name.contains('/') || name.contains('\\')) continue;
      try {
        final bytes = base64Decode('${entry.value}');
        final target = name.startsWith('diary_')
            ? '${diaryDir.path}${Platform.pathSeparator}$name'
            : '${widgetDir.path}${Platform.pathSeparator}$name';
        await File(target).writeAsBytes(bytes, flush: true);
        restored++;
      } catch (e) {
        KazumiLogger().w('BackupImages: 还原图片失败 $name', error: e);
      }
    }
    return restored;
  }

  /// 导入后把数据里被打包图片的绝对路径改写成新机器上的真实路径。
  ///
  /// 只对 [images] 里出现过的文件名动手，避免误改无关路径。返回重写条数。
  static Future<int> rewritePaths(Map<String, dynamic> data) async {
    final raw = data[imagesKey];
    if (raw is! Map || raw.isEmpty) return 0;
    final support = await AppPaths.supportPath();
    final mapping = <String, String>{};
    for (final key in raw.keys) {
      final name = '$key';
      final folder = name.startsWith('diary_') ? 'diary_images' : 'widget_covers';
      final target =
          '$support${Platform.pathSeparator}$folder${Platform.pathSeparator}$name';
      if (await File(target).exists()) mapping[name] = target;
    }
    if (mapping.isEmpty) return 0;

    var count = 0;

    String fix(String path) {
      final name = p.basename(path);
      final replacement = mapping[name];
      if (replacement == null) return path;
      if (path == replacement) return path;
      count++;
      return replacement;
    }

    void fixAnimeList(Object? rawList) {
      if (rawList is! List) return;
      for (final item in rawList) {
        if (item is Map && item['coverLocalPath'] != null) {
          item['coverLocalPath'] = fix('${item['coverLocalPath']}');
        }
      }
    }

    void fixDiaryList(Object? rawList) {
      if (rawList is! List) return;
      for (final item in rawList) {
        if (item is! Map) continue;
        final images = item['images'];
        if (images is List) {
          item['images'] = [for (final image in images) fix('$image')];
        }
      }
    }

    fixAnimeList(data['anime']);
    fixDiaryList(data['diaries']);

    final widgets = data['widgets'];
    if (widgets is Map) {
      final tiers = widgets['tierLists'];
      if (tiers is List) {
        for (final project in tiers) {
          if (project is! Map) continue;
          for (final group in _asMaps(project['tiers'])) {
            for (final item in _asMaps(group['items'])) {
              if (item.containsKey('imagePath')) {
                item['imagePath'] = fix('${item['imagePath']}');
              }
            }
          }
          for (final item in _asMaps(project['pool'])) {
            if (item.containsKey('imagePath')) {
              item['imagePath'] = fix('${item['imagePath']}');
            }
          }
        }
      }
      final awards = widgets['awardProjects'];
      if (awards is List) {
        for (final project in awards) {
          if (project is! Map) continue;
          for (final item in _asMaps(project['awards'])) {
            if (item.containsKey('coverPath')) {
              item['coverPath'] = fix('${item['coverPath']}');
            }
          }
        }
      }
    }
    return count;
  }

  /// 页面显示时的本地路径兜底：数据里存的是绝对路径，换机器后失效，
  /// 这里按文件名在两个私有目录里找。
  static Future<String> resolveLocalPath(String storedPath) async {
    if (storedPath.trim().isEmpty) return '';
    final file = File(storedPath);
    if (await file.exists()) return storedPath;
    final name = p.basename(storedPath);
    final support = await AppPaths.supportPath();
    for (final folder in ['widget_covers', 'diary_images']) {
      final candidate =
          '$support${Platform.pathSeparator}$folder${Platform.pathSeparator}$name';
      if (await File(candidate).exists()) return candidate;
    }
    return '';
  }
}
