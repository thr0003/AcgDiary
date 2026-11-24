import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/network/proxy_aware_image_cache_manager.dart';
import 'package:acg_diary/services/storage/app_paths.dart';

/// 盘点类作品（从夯到拉 / 最佳盘点）的封面缓存。
///
/// 铁律：数据库已入库番剧缓存；年鉴临时浏览不缓存；**盘点里的番剧要缓存**
/// （持久作品的一部分，否则离线裂图、导出海报无图）；本地自选图片复制进私有目录。
///
/// 这里统一用应用自己的 `ProxyAwareImageCacheManager` 拉图（走应用内代理 / ECH），
/// 再把文件复制到 `%APPDATA%\AcgDiary\widget_covers`，不引用原路径、不依赖缓存过期。
class WidgetCoverService {
  WidgetCoverService._();

  static const String _folder = 'widget_covers';

  static Future<Directory> _coverDir() async {
    final dir = Directory(
      '${await AppPaths.supportPath()}${Platform.pathSeparator}$_folder',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 网络封面 → 私有目录副本。失败返回空串（调用方退回网络地址兜底）。
  static Future<String> cacheRemote(
    String url, {
    String prefix = 'cover',
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    try {
      final dir = await _coverDir();
      final cached = await ProxyAwareImageCacheManager.instance.getSingleFile(
        trimmed,
      );
      final rawExt = p.extension(cached.path);
      final ext = rawExt.isEmpty || rawExt.length > 5 ? '.jpg' : rawExt;
      final target =
          '${dir.path}${Platform.pathSeparator}'
          '${prefix}_${DateTime.now().microsecondsSinceEpoch}$ext';
      await cached.copy(target);
      return target;
    } catch (e) {
      KazumiLogger().w('Widgets: 缓存封面失败 $trimmed', error: e);
      return '';
    }
  }

  /// 本地选图 → 私有目录副本（不引用原路径，防原文件被移走后裂图）。
  static Future<String> copyLocalImage(String source) async {
    if (source.trim().isEmpty) return '';
    try {
      final dir = await _coverDir();
      final ext = p.extension(source);
      final target =
          '${dir.path}${Platform.pathSeparator}'
          'local_${DateTime.now().microsecondsSinceEpoch}'
          '${ext.isEmpty ? '.png' : ext}';
      await File(source).copy(target);
      return target;
    } catch (e) {
      KazumiLogger().w('Widgets: 复制本地图片失败 $source', error: e);
      return '';
    }
  }
}
