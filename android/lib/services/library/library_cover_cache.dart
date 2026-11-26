import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/network/proxy_aware_image_cache_manager.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';

/// 「数据库图片本地保存」：封面首次显示时，把网络图复制一份到私有目录。
///
/// 只在开关打开时工作，且是**懒**的——入库时不下载，列表滚到哪张就存哪张。
/// 下载本来就由 `CachedNetworkImage` 发起，这里只是等它落盘后复制一份，
/// 所以不额外产生网络请求。
///
/// 复制完成后写回 `AnimeEntry.coverLocalPath`（只写文件名），下次显示
/// `coverSource` 就解析成本地文件，不再经过临时缓存。
class LibraryCoverCache {
  LibraryCoverCache._();

  /// 本会话已经处理过的 URL，避免每次重建都重试。
  static final Set<String> _handled = <String>{};
  static final Set<String> _inFlight = <String>{};

  static bool get enabled =>
      GStorage.getSetting(AppSettings.libraryImageLocalSave);

  /// 显示路径调用：拿不到入口没关系，重复调用是安全的。
  static Future<void> solidify(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return;
    }
    if (!enabled) return;
    if (_handled.contains(trimmed) || _inFlight.contains(trimmed)) return;

    final keys = LibraryStore.instance.animeKeysForCover(trimmed);
    // 搜索页 / 详情页里没入库的封面不固化，那是临时浏览。
    if (keys.isEmpty) return;
    if (keys.every(LibraryStore.instance.hasLocalCover)) {
      _handled.add(trimmed);
      return;
    }

    _inFlight.add(trimmed);
    try {
      // 不要用 `getSingleFile`：那会自己再发一次请求。`CachedNetworkImage` 此刻
      // 正在下载，两个请求同时往同一个缓存文件里写会互相踩。这里只轮询缓存
      // 是否已经落盘（元数据是写完之后才登记的，命中即代表文件完整）。
      final cached = await _waitForCache(trimmed);
      if (cached == null) return; // 这次没等到，下次重建再试
      final ext = _extensionOf(cached.path);
      // 命名必须是确定性的：同一个 key 永远得到同一个名字，两台机器才能收敛。
      final fileName = 'cover_${_sanitizeKey(keys.first)}$ext';
      final dir = await CoverPaths.coversDir();
      if (!await dir.exists()) await dir.create(recursive: true);
      final target = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (!await target.exists()) {
        await cached.copy(target.path);
      }
      CoverPaths.register(fileName, target.path);
      for (final key in keys) {
        await LibraryStore.instance.setAnimeCoverLocalPath(key, fileName);
      }
      _handled.add(trimmed);
    } catch (e) {
      // 失败就保持网络显示，下次重建再试。
      KazumiLogger().w('CoverCache: 固化封面失败 $trimmed', error: e);
    } finally {
      _inFlight.remove(trimmed);
    }
  }

  /// 等缓存落盘，最多约 2.4 秒。封面一般几百毫秒就下完。
  static Future<File?> _waitForCache(String url) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final cached = await ProxyAwareImageCacheManager.instance.getFileFromCache(
        url,
      );
      if (cached != null) return cached.file;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return null;
  }

  /// 缓存文件名可能没有扩展名，或带着 `.file` 这种占位后缀。
  static String _extensionOf(String path) {
    final ext = p.extension(path).toLowerCase();
    if (ext.length < 2 || ext.length > 5) return '.jpg';
    return ext;
  }

  /// `bgm-123` / `local-1699…` 本身是安全的，仍兜一层非法字符。
  static String _sanitizeKey(String key) {
    final cleaned = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'unknown' : cleaned;
  }
}
