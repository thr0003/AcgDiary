import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';

/// 图片占用统计与清理。
///
/// 两处来源：
/// - **临时缓存**：`<临时目录>/libCachedImageData`，`CachedNetworkImage` 自己
///   维护的，30 天过期、上限 200 条，随时可以清；
/// - **私有副本**：`widget_covers/cover_*`，开关打开后「首次显示就固化」存下来
///   的番剧封面。这是本地资产，开关打开时不删。
class ImageCacheService {
  Stream<File> _tempFiles() async* {
    final temporary = await getTemporaryDirectory();
    final directory =
        Directory(p.join(temporary.path, DefaultCacheManager.key));
    if (!await directory.exists()) return;
    yield* directory
        .list(recursive: true, followLinks: false)
        .where((entry) => entry is File)
        .cast<File>();
  }

  /// `widget_covers` 里的番剧封面副本（`cover_` 前缀）。
  /// 盘点封面 `tier_` / `award_` 和自己选的图 `local_` 不算在内。
  Stream<File> _coverCopyFiles() async* {
    final directory = await CoverPaths.coversDir();
    if (!await directory.exists()) return;
    yield* directory
        .list(followLinks: false)
        .where((entry) => entry is File)
        .cast<File>()
        .where((file) => CoverPaths.isCoverCopy(file.path));
  }

  /// 临时缓存 + 私有副本合计，和「点一下能清掉多少」对齐。
  Future<int> sizeInBytes() async =>
      await tempSizeInBytes() + await coverCopySizeInBytes();

  Future<int> tempSizeInBytes() async {
    var bytes = 0;
    await for (final file in _tempFiles()) {
      // Files may expire during enumeration.
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.file) bytes += stat.size;
    }
    return bytes;
  }

  Future<int> coverCopySizeInBytes() async {
    var bytes = 0;
    await for (final file in _coverCopyFiles()) {
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.file) bytes += stat.size;
    }
    return bytes;
  }

  /// 清除图片缓存。
  ///
  /// [includeCoverCopies] 为 true（开关关闭时）连私有副本一起删，并把档案里的
  /// 引用置空——不置空的话 `coverSource` 会指向不存在的文件，界面一片占位图。
  /// 开关打开时只清临时缓存：私有副本是本地资产，删了要重新下载。
  Future<void> clear({required bool includeCoverCopies}) async {
    // Include orphaned files, but leave images cached after this snapshot.
    final files = await _tempFiles().toList();
    await DefaultCacheManager().emptyCache();
    for (final file in files) {
      try {
        await file.delete();
      } on PathNotFoundException {
        // Already removed by the cache manager.
      }
    }

    if (includeCoverCopies) {
      final copies = await _coverCopyFiles().toList();
      for (final file in copies) {
        try {
          await file.delete();
        } on PathNotFoundException {
          // 已被别的路径删掉。
        }
      }
      await LibraryStore.instance.clearAnimeCoverLocalPaths();
      await CoverPaths.reload();
    }

    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }
}
