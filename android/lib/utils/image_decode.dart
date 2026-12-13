import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

/// 给 `Image.file` 算解码宽度（`cacheWidth`）。
///
/// 不传 `cacheWidth` 时引擎按**原图分辨率**解码：手机拍的一张 4000×3000 照片
/// 解出来就是 48 MB，日记列表里一次铺三张、点进详情页再按原图解一遍 —— 首帧
/// 必掉；之后再进因为图片缓存命中就顺了（2026-12-08 用户报的「第一次点卡、
/// 多点几次就流畅」）。
///
/// **只给宽度、不给高度**：两个都传时 `ResizeImage` 会把图强行缩放到那个尺寸
/// （不保持比例），再交给 `BoxFit` 裁切 / 适配就会变形；只给宽度时高度由引擎
/// 按原比例算，方图、竖图都不会拉扁，内存也只跟宽度成正比。
///
/// [maxPixels] 兜个上限：平板 / 高像素密度屏也没必要按物理像素解一张 4K 图。
int? imageDecodeWidth(
  BuildContext context,
  double logicalWidth, {
  int maxPixels = 2048,
}) {
  if (!logicalWidth.isFinite || logicalWidth <= 0) return null;
  final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  final pixels = (logicalWidth * dpr).round();
  if (pixels <= 0) return null;
  return pixels > maxPixels ? maxPixels : pixels;
}

/// 进二级页之前，把这张本地图按「目标页会用的尺寸」先解进内存。
///
/// 转场只有 300 ms 上下，等目标页自己解就赶不上，第一帧会掉一下；预热之后
/// 目标页拿到的是已经解好、已经上传成纹理的图。
///
/// 解码宽度必须与目标页 `Image.file(cacheWidth: …)` 完全一致 —— 同一个
/// `ResizeImage` 才是同一个缓存键。所以两边都走 [imageDecodeWidth]，
/// 而且这里用 `ResizeImage.resizeIfNeeded`：它和 `Image.file` 内部生成的
/// provider 逐字段相同（都带 `allowUpscaling: false`），自己 `new` 一个
/// `ResizeImage` 默认 `allowUpscaling: true`，键就对不上了。
void precacheLocalImage(
  BuildContext context,
  String path,
  double logicalWidth,
) {
  final width = imageDecodeWidth(context, logicalWidth);
  if (width == null) return;
  final file = File(path);
  if (!file.existsSync()) return;
  final provider = ResizeImage.resizeIfNeeded(width, null, FileImage(file));
  // 预热失败无所谓（文件坏了 / 权限没了），目标页自己的 errorBuilder 会兜住；
  // 不接 onError 的话 `precacheImage` 会把异常报成 FlutterError 刷红日志。
  unawaited(precacheImage(provider, context, onError: (error, stack) {}));
}
