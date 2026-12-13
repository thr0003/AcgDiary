import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:acg_diary/bean/card/network_img_layer.dart';

/// 页头封面模糊背景：降采样 + 高斯模糊 + 底部渐隐。
///
/// 原本是 `info_page.dart` 里的私有实现，详情页也要同款效果，抽到这里共用。
class HeaderBlurBackground extends StatelessWidget {
  const HeaderBlurBackground({
    super.key,
    required this.imageUrl,
    this.opacity = 0.4,
    this.fadeStart = 0.8,
    this.bottomFeatherHeight = 48,
    this.topScrimHeight = 0,
    this.topScrimOpacity = 0.72,
  });

  static const double _downsample = 0.5;
  static const double _blurSigma = 15.0;
  static const double _edgeBleed = 32.0;

  final String imageUrl;

  /// 模糊层强度。头部用 0.4；铺满整页时（详情页）会压到 0.3 上下，
  /// 否则下面的文字压不住，看着发花。
  final double opacity;

  /// 从自身高度的百分之多少开始往下渐隐到页面底色。
  /// 头部默认 0.8（只有最底下一小截化开）；整页背景会提前到 0.6 左右，
  /// 让下半屏慢慢回到干净底色，长列表读起来才不累。
  final double fadeStart;

  /// 底部渐隐带的高度。
  final double bottomFeatherHeight;

  /// 顶部压一层页面底色的高度（0 = 不压）。整页背景时用它垫在状态栏 +
  /// 顶栏后面，图标才不会被花掉的封面图吃掉对比度。
  final double topScrimHeight;
  final double topScrimOpacity;

  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) {
          return const SizedBox.shrink();
        }

        final rasterWidth = width * _downsample;
        final rasterHeight = (height + _edgeBleed) * _downsample;

        final backgroundColor = Theme.of(context).scaffoldBackgroundColor;

        // 模糊 + ShaderMask（一次全屏 saveLayer）本身很贵，但内容成型之后
        // 就不会再变：外面包一层 RepaintBoundary，转场平移、滚动只是搬一张
        // 已经栅格化的图层，不用每帧重做全屏模糊。进详情页第一帧卡的主因
        // 之一（2026-12-08）。
        return RepaintBoundary(
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ShaderMask(
                  shaderCallback: (bounds) {
                    return LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: const [
                        Colors.white,
                        Colors.transparent,
                      ],
                      stops: [fadeStart, 1],
                    ).createShader(bounds);
                  },
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: RepaintBoundary(
                      child: Transform.scale(
                        scale: 1 / _downsample,
                        alignment: Alignment.topCenter,
                        filterQuality: FilterQuality.low,
                        child: SizedBox(
                          width: rasterWidth,
                          height: rasterHeight,
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: _blurSigma * _downsample,
                              sigmaY: _blurSigma * _downsample,
                            ),
                            child: NetworkImgLayer(
                              src: imageUrl,
                              width: rasterWidth,
                              height: rasterHeight,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              filterQuality: FilterQuality.low,
                              color: Colors.white.withValues(alpha: opacity),
                              colorBlendMode: BlendMode.modulate,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (topScrimHeight > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: topScrimHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            backgroundColor.withValues(alpha: topScrimOpacity),
                            backgroundColor.withValues(
                              alpha: topScrimOpacity * 0.45,
                            ),
                            backgroundColor.withValues(alpha: 0),
                          ],
                          stops: const [0, 0.6, 1],
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: bottomFeatherHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          backgroundColor.withValues(alpha: 0),
                          backgroundColor.withValues(alpha: 0.55),
                          backgroundColor,
                        ],
                        stops: const [0, 0.72, 1],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
