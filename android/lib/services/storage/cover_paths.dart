import 'dart:io';

import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/utils/file_names.dart';

/// 私有图片目录（`widget_covers` / `diary_images`）的「文件名 → 绝对路径」索引。
///
/// 数据里不再保存绝对路径，只保存文件名（如 `cover_bgm-123.jpg`）。原因：
///
/// - 绝对路径带机器信息，WebDAV 同步到另一台机器后必然失效，而且会让
///   `mergeJson` 的「内容是否相同」判断永远不相等，两台机器互相覆盖；
/// - 文件名是机器无关的，同一个 key 在两台机器上得到同一个名字，同步后收敛。
///
/// 代价是显示时要查一次表，所以这里在启动时扫一遍目录建索引，之后纯内存查。
/// 任何会改变目录内容的操作（固化新副本、清除缓存、导入还原）都要 [reload]
/// 或 [register]。
class CoverPaths {
  CoverPaths._();

  static const String coversFolder = 'widget_covers';
  static const String diaryFolder = 'diary_images';

  static final Map<String, String> _index = <String, String>{};
  static Future<void>? _loading;
  static bool _loaded = false;

  static bool get isReady => _loaded;

  /// 启动时调用一次。重复调用不会重复扫描。
  static Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  static Future<void> _load() async {
    _index.clear();
    for (final folder in const [coversFolder, diaryFolder]) {
      final dir = await _subDir(folder);
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File) {
            _index[baseNameOf(entity.path)] = entity.path;
          }
        }
      } catch (_) {
        // 单个目录读失败不影响其它目录。
      }
    }
    _loaded = true;
  }

  /// 清空重建索引（清除缓存、导入还原之后调用）。
  static Future<void> reload() async {
    _loaded = false;
    _loading = null;
    await ensureLoaded();
  }

  /// 数据里存的是文件名或旧的绝对路径，统一按 basename 查。
  static String? resolve(String stored) {
    final trimmed = stored.trim();
    if (trimmed.isEmpty) return null;
    return _index[baseNameOf(trimmed)];
  }

  /// 新写入一份副本后立刻登记，不用等下一次全量扫描。
  static void register(String fileName, String absolutePath) {
    _index[fileName] = absolutePath;
  }

  static Future<Directory> coversDir() => _subDir(coversFolder);

  static Future<Directory> _subDir(String folder) async {
    final path = '${await AppPaths.supportPath()}${Platform.pathSeparator}$folder';
    return Directory(path);
  }

  /// 番剧封面副本：`cover_<key>.<ext>`。清除缓存时只删这一类，
  /// 盘点封面（`tier_` / `award_`）和自己选的图（`local_`）不动。
  static bool isCoverCopy(String path) =>
      baseNameOf(path).toLowerCase().startsWith('cover_');
}
