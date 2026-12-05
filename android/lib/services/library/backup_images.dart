import 'dart:convert';
import 'dart:io';

import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/utils/file_names.dart';

/// 备份里的图片打包 / 还原。
///
/// 打包格式有两条通道：
/// - **zip**（`导出数据` / `导出数据（连封面缓存）`）：`data.json` + `images/<文件名>`，
///   图片按原始字节存，不膨胀，可以边写边落盘；
/// - **旧 JSON**（`images: 文件名 → base64`）：只用于读老备份，不再产出。
///
/// 打不打图片看文件名前缀，跟「图片是不是用户自己的东西」对齐：
/// - `diary_`：**日记配图**（全软件唯一用户自己加的图），默认导出必带；
/// - `tier_` / `award_` / `cover_`：从网络抓下来又存到本地的封面副本，
///   属于可重下的缓存，只有「连封面缓存」那次导出、以及导入还原时才带上。
///
/// 早先还有个 `local_`（盘点里本地选图的副本），该功能已删，这里不再认它。
class BackupImages {
  BackupImages._();

  static const String imagesKey = 'images';

  static const String zipDataEntry = 'data.json';
  static const String zipImagesPrefix = 'images/';

  /// 判断一个路径是不是需要打包的本地图片。
  /// [includeCache] 为 true 时，私有目录里的封面副本也一并打。
  static bool isPackable(String path, {required bool includeCache}) {
    if (path.trim().isEmpty) return false;
    final name = baseNameOf(path).toLowerCase();
    // 日记配图：always 打包。
    if (name.startsWith('diary_')) return true;
    // 私有目录里的副本：打包图片时一并带。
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

  /// zip 导出用：把数据里提到的图片逐个解析成本机真实文件。
  ///
  /// 数据里的番剧封面只存文件名，要经过 [CoverPaths] 才找得到；日记配图和
  /// 小组件封面存的仍是绝对路径，直接读即可。找不到的跳过，不阻塞导出。
  ///
  /// [includeCache] 为 false 时只收用户自己加的图，不带 `cover_` 网络封面缓存。
  static Future<List<({File file, String name})>> collectFiles(
    Map<String, dynamic> data, {
    bool includeCache = true,
  }) async {
    final result = <({File file, String name})>[];
    final seen = <String>{};
    for (final raw in collectPaths(data, includeCache: includeCache)) {
      final name = baseNameOf(raw);
      if (name.isEmpty || !seen.add(name)) continue;
      File? file;
      final direct = File(raw);
      if (await direct.exists()) {
        file = direct;
      } else {
        final resolved = CoverPaths.resolve(raw);
        if (resolved != null) file = File(resolved);
      }
      if (file == null) continue;
      result.add((file: file, name: name));
    }
    return result;
  }

  static List<Map<String, dynamic>> _asMaps(Object? raw) => raw is List
      ? raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList()
      : const [];

  /// 数据里引用的图片文件名（已按 basename 归一、去重）。
  ///
  /// WebDAV 图片同步用它算「这台机器有哪些图」——远端 / 本地比的都是文件名，
  /// 不比较绝对路径。
  static List<String> packableNames(
    Map<String, dynamic> data, {
    bool includeCache = false,
  }) {
    final names = <String>{};
    for (final raw in collectPaths(data, includeCache: includeCache)) {
      final name = baseNameOf(raw);
      if (name.isNotEmpty) names.add(name);
    }
    return names.toList();
  }

  /// 旧 JSON 备份的图片还原：`文件名 → base64`。
  static Future<Map<String, String>> restore(Map<String, dynamic> data) async {
    final raw = data[imagesKey];
    if (raw is! Map) return const <String, String>{};
    final files = <String, List<int>>{};
    for (final entry in raw.entries) {
      try {
        files['${entry.key}'] = base64Decode('${entry.value}');
      } catch (e) {
        KazumiLogger().w('BackupImages: 解码图片失败 ${entry.key}', error: e);
      }
    }
    return restoreEntries(files);
  }

  /// 把 `文件名 → 字节` 落到私有目录，返回 `文件名 → 本机绝对路径`。
  ///
  /// 落点按前缀决定：`diary_` → `diary_images/`，其余 → `widget_covers/`。
  static Future<Map<String, String>> restoreEntries(
    Map<String, List<int>> files,
  ) async {
    if (files.isEmpty) return const <String, String>{};
    final support = await AppPaths.supportPath();
    final sep = Platform.pathSeparator;
    final diaryDir = Directory('$support${sep}diary_images');
    final widgetDir = Directory('$support${sep}widget_covers');
    await diaryDir.create(recursive: true);
    await widgetDir.create(recursive: true);

    final mapping = <String, String>{};
    for (final entry in files.entries) {
      final name = entry.key;
      if (name.isEmpty || name.contains('/') || name.contains('\\')) continue;
      try {
        final folder = name.startsWith('diary_') ? diaryDir : widgetDir;
        final target = '${folder.path}$sep$name';
        await File(target).writeAsBytes(entry.value, flush: true);
        mapping[name] = target;
      } catch (e) {
        KazumiLogger().w('BackupImages: 还原图片失败 $name', error: e);
      }
    }
    await CoverPaths.reload();
    return mapping;
  }

  /// 删除本机「已经没有任何数据引用」的日记配图，返回删除张数。
  ///
  /// 场景：在另一台设备上删掉一张配图并同步过来之后，本机那个文件还在
  /// （日记已经不再引用它），白占空间。这里在每次同步成功后扫一遍。
  ///
  /// 四条安全线，缺一条都可能误删：
  /// 1. **只处理 `diary_` 前缀** —— 绝不碰 `widget_covers/` 里能重下的封面缓存；
  /// 2. **引用集合为空时一张都不删** —— 数据异常时不能把图全清了；
  /// 3. 只删文件，不递归、不删目录；
  /// 4. 只在同步成功之后由调用方触发（半截数据下不扫）。
  static Future<int> pruneLocalOrphans(Map<String, dynamic> data) async {
    final referenced = <String>{
      for (final name in packableNames(data))
        if (name.startsWith('diary_')) name,
    };
    // 安全线 2。
    if (referenced.isEmpty) return 0;

    final support = await AppPaths.supportPath();
    final dir = Directory('$support${Platform.pathSeparator}diary_images');
    if (!await dir.exists()) return 0;

    var removed = 0;
    List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } catch (e) {
      KazumiLogger().w('BackupImages: 列出本地配图失败', error: e);
      return 0;
    }
    for (final entity in entries) {
      if (entity is! File) continue;
      final name = baseNameOf(entity.path);
      if (!name.startsWith('diary_')) continue;
      if (referenced.contains(name)) continue;
      try {
        await entity.delete();
        removed++;
      } catch (e) {
        KazumiLogger().w('BackupImages: 删除本地孤儿图失败 $name', error: e);
      }
    }
    if (removed > 0) {
      await CoverPaths.reload();
      KazumiLogger().i('BackupImages: 已清理 $removed 张无人引用的本地配图');
    }
    return removed;
  }

  /// 导入后把数据里的图片路径改成本机可用的形式。
  ///
  /// - 番剧封面：统一写**文件名**；对应文件没进包（或本来就找不到）就置空，
  ///   让 `coverSource` 退回网络地址，而不是指向一个不存在的路径；
  /// - 日记 / 小组件：写本机绝对路径。
  ///
  /// 返回改写条数。
  static Future<int> rewritePaths(
    Map<String, dynamic> data, {
    Map<String, String>? mapping,
  }) async {
    final available = <String, String>{...?mapping};
    var count = 0;

    /// 日记 / 小组件：优先用刚还原的映射，其次按文件名在私有目录里找。
    String fixFile(String stored) {
      final name = baseNameOf(stored);
      final target = available[name] ?? CoverPaths.resolve(stored);
      if (target == null) return stored;
      if (stored == target) return stored;
      count++;
      return target;
    }

    /// 番剧封面：只留文件名。
    String fixCover(String stored) {
      if (stored.trim().isEmpty) return '';
      final name = baseNameOf(stored);
      final target = available[name] ?? CoverPaths.resolve(stored);
      count++;
      return target == null ? '' : name;
    }

    final animeRaw = data['anime'];
    if (animeRaw is List) {
      for (final item in animeRaw) {
        if (item is! Map) continue;
        if (item['coverLocalPath'] != null) {
          item['coverLocalPath'] = fixCover('${item['coverLocalPath']}');
        }
      }
    }

    final diaryRaw = data['diaries'];
    if (diaryRaw is List) {
      for (final item in diaryRaw) {
        if (item is! Map) continue;
        final images = item['images'];
        if (images is List) {
          item['images'] = [for (final image in images) fixFile('$image')];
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
              if (item.containsKey('imagePath')) {
                item['imagePath'] = fixFile('${item['imagePath']}');
              }
            }
          }
          for (final item in _asMaps(project['pool'])) {
            if (item.containsKey('imagePath')) {
              item['imagePath'] = fixFile('${item['imagePath']}');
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
              item['coverPath'] = fixFile('${item['coverPath']}');
            }
          }
        }
      }
    }
    return count;
  }

  /// 页面显示时的本地路径兜底：数据里可能存的是旧版本的绝对路径，
  /// 换机器后失效，这里按文件名在两个私有目录里找。
  static Future<String> resolveLocalPath(String storedPath) async {
    if (storedPath.trim().isEmpty) return '';
    final file = File(storedPath);
    if (await file.exists()) return storedPath;
    return CoverPaths.resolve(storedPath) ?? '';
  }
}
