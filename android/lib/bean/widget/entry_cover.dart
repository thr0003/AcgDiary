import 'dart:io';

import 'package:flutter/material.dart';

import 'package:acg_diary/bean/card/network_img_layer.dart';

/// 番剧封面。
///
/// **不要用裸 `Image.network`**：它走 `dart:io` 原生 HttpClient，既不走应用内
/// 代理，也不走 Bangumi 图床的 ECH 通道，在国内网络下几乎必然加载失败
/// （lain.bgm.tv 会被 reset）。统一用 [NetworkImgLayer]，它基于
/// `CachedNetworkImage` + 项目自定义的 `ProxyAwareImageCacheManager`。
class EntryCover extends StatelessWidget {
  const EntryCover({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.emptyIconSize = 18,
    this.placeholderColor,
  });

  final String url;
  final BoxFit fit;
  final double emptyIconSize;
  final Color? placeholderColor;

  @override
  Widget build(BuildContext context) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      return _placeholder(
        icon: Icons.image_not_supported_outlined,
      );
    }

    // 本地图片（本地建档 / 手动换图）：直接读文件，不走网络。
    if (!_isRemote(trimmed)) {
      final path = trimmed.startsWith('file://')
          ? trimmed.substring(7)
          : trimmed;
      final file = File(path);
      if (!file.existsSync()) {
        return _placeholder(icon: Icons.image_not_supported_outlined);
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : 120.0;
          final height =
              constraints.maxHeight.isFinite && constraints.maxHeight > 0
              ? constraints.maxHeight
              : 160.0;
          return Image.file(
            file,
            width: width,
            height: height,
            fit: fit,
            errorBuilder: (context, error, stack) =>
                _placeholder(icon: Icons.broken_image_outlined),
          );
        },
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // NetworkImgLayer 要用具体尺寸算解码分辨率，这里按父约束兜底。
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 120.0;
        final height =
            constraints.maxHeight.isFinite && constraints.maxHeight > 0
                ? constraints.maxHeight
                : 160.0;
        return NetworkImgLayer(
          src: trimmed,
          width: width,
          height: height,
          fit: fit,
          borderRadius: BorderRadius.zero,
        );
      },
    );
  }

  static bool _isRemote(String value) =>
      value.startsWith('http://') || value.startsWith('https://');

  Widget _placeholder({required IconData icon}) {
    return ColoredBox(
      color: placeholderColor ?? Colors.black12,
      child: Center(
        child: Icon(icon, size: emptyIconSize),
      ),
    );
  }
}
