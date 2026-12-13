import 'dart:io';

import 'package:flutter/material.dart';

import 'package:acg_diary/bean/card/network_img_layer.dart';
import 'package:acg_diary/utils/image_decode.dart';

/// 盘点里的封面：优先读私有目录副本，读不到再回网络，都没有就显示占位。
///
/// 走 `Image.file` 而不是 `Image.network`：这些封面已经缓存到
/// `%APPDATA%\AcgDiary\widget_covers`，离线也要能看到，导出海报也要有图。
class WidgetCoverTile extends StatelessWidget {
  const WidgetCoverTile({
    super.key,
    this.path = '',
    this.url = '',
    this.fit = BoxFit.cover,
    this.iconSize = 16,
  });

  final String path;
  final String url;
  final BoxFit fit;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    if (path.trim().isNotEmpty && File(path).existsSync()) {
      return LayoutBuilder(
        // 卡片里的封面格子只有一百出头，按原图分辨率解码纯属浪费。
        builder: (context, box) => Image.file(
          File(path),
          fit: fit,
          filterQuality: FilterQuality.medium,
          cacheWidth: imageDecodeWidth(context, box.maxWidth),
          errorBuilder: (context, _, _) => _networkOrPlaceholder(context),
        ),
      );
    }
    return _networkOrPlaceholder(context);
  }

  Widget _networkOrPlaceholder(BuildContext context) {
    if (url.trim().isEmpty) return _placeholder(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 80.0;
        final height =
            constraints.maxHeight.isFinite && constraints.maxHeight > 0
            ? constraints.maxHeight
            : 108.0;
        return NetworkImgLayer(
          src: url.trim(),
          width: width,
          height: height,
          fit: fit,
          borderRadius: BorderRadius.zero,
        );
      },
    );
  }

  Widget _placeholder(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.image_not_supported_outlined,
          size: iconSize,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
