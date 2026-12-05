import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/card/network_img_layer.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';

/// 时间表 / 年鉴共用的两种展示形态：封面墙格子 + 2:1 卡片。
///
/// 尺寸全部沿数据库页那套：封面墙按 168 切列、封面 158 × 245；
/// 卡片 2:1、最小卡宽 200。改这里等于三个页面一起改，别再各写一份。

/// 封面墙的列数 / 格高（与数据库封面墙同一个公式）。
class BangumiCoverLayout {
  const BangumiCoverLayout._({
    required this.columns,
    required this.coverHeight,
  });

  static const double minCellWidth = 168;
  static const double crossSpacing = 12;
  static const double mainSpacing = 14;

  /// 封面 158 : 245 等比缩放。
  static const double coverRatio = 245 / 158;

  /// 封面下方：间距 6 + 两行标题 31 + 底部余量 10。
  static const double textBlock = 47;

  factory BangumiCoverLayout.of(double width, {double horizontalInset = 0}) {
    final usable = (width - horizontalInset * 2).clamp(0.0, double.infinity);
    final columns = (width / minCellWidth).floor().clamp(2, 8);
    final cellWidth = (usable - crossSpacing * (columns - 1)) / columns;
    return BangumiCoverLayout._(
      columns: columns,
      coverHeight: (cellWidth < 1 ? 1.0 : cellWidth) * coverRatio,
    );
  }

  final int columns;
  final double coverHeight;

  /// 一个格子的总高（封面 + 标题区），直接喂 `mainAxisExtent`。
  double get cellExtent => coverHeight + textBlock;
}

/// 2:1 卡片的列数 / 卡宽（与数据库「卡片」视图同一套规则）。
class BangumiCardLayout {
  const BangumiCardLayout._({required this.columns, required this.cardWidth});

  static const double gap = 10;
  static const double minCardWidth = 200;

  /// [usableWidth] 是已经扣掉左右内边距的可用宽度。
  ///
  /// 列数只由可用宽度算（round，不是 floor）——与数据库「卡片」视图的
  /// `_AnimeList` 同一套规则。2026-12-05 去掉了永远不会生效的
  /// `phonePortrait` 参数（桌面端恒为 false），保住两端源码一致。
  factory BangumiCardLayout.of(double usableWidth) {
    final avail = usableWidth.clamp(0.0, double.infinity);
    final columns = ((avail + gap) / (minCardWidth + gap)).round().clamp(2, 12);
    final cardWidth = (avail - gap * (columns - 1)) / columns;
    return BangumiCardLayout._(
      columns: columns,
      cardWidth: cardWidth < 1 ? 1.0 : cardWidth,
    );
  }

  final int columns;
  final double cardWidth;

  double get cardHeight => cardWidth / 2;
}

String bangumiDisplayTitle(BangumiItem item) =>
    item.nameCn.trim().isEmpty ? item.name : item.nameCn;

String bangumiCoverUrl(BangumiItem item) =>
    item.images['large'] ?? item.images['common'] ?? '';

/// 封面墙格子：封面 + 两行标题，点一下进 Bangumi 详情页。
class BangumiCoverCell extends StatelessWidget {
  const BangumiCoverCell({
    super.key,
    required this.item,
    required this.coverHeight,
    required this.onTap,
  });

  final BangumiItem item;
  final double coverHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final url = bangumiCoverUrl(item);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: coverHeight,
              width: double.infinity,
              child: url.trim().isEmpty
                  ? ColoredBox(
                      color: colors.surfaceContainerHigh,
                      child: Icon(
                        Icons.image_not_supported_outlined,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : NetworkImgLayer(
                      src: url,
                      width: coverHeight * 3 / 4,
                      height: coverHeight,
                      fit: BoxFit.cover,
                      borderRadius: BorderRadius.zero,
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              bangumiDisplayTitle(item),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 2:1 卡片：左竖版封面 + 右标题（顶部对齐、最多三行），与数据库卡片一致。
class BangumiCardTile extends StatelessWidget {
  const BangumiCardTile({super.key, required this.item, required this.onTap});

  final BangumiItem item;
  final VoidCallback onTap;

  static const double _titleFontSize = 13.5;
  static const double _titleHeight = 1.3;
  static const double _titleLineBox = _titleFontSize * _titleHeight;

  /// 封面宽 = 高 × 该系数。原来是 2/3（≈0.667，标准竖版海报），
  /// 2026-12-03 用户要「图片再大一点」，放宽到 0.72：同一高度下再宽 8%，
  /// 海报按 `BoxFit.cover` 裁掉一点点上下边，不拉伸。
  static const double _coverWidthFactor = 0.72;

  static const double _coverInset = 4;
  static const double _coverInsetTotal = _coverInset * 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // 上下各留 4（8 → 6 → 4）：与数据库「卡片」视图同一套留白，
            // 封面跟着放大一圈（用户 2026-12-03：「封面/图片再大一点」）。
            final coverHeight = (constraints.maxHeight - _coverInsetTotal).clamp(
              0.0,
              double.infinity,
            );
            final titleLines = (coverHeight / _titleLineBox).floor().clamp(1, 3);
            final url = bangumiCoverUrl(item);
            return Padding(
              padding: const EdgeInsets.all(_coverInset),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: coverHeight * _coverWidthFactor,
                      child: url.trim().isEmpty
                          ? ColoredBox(
                              color: colors.surfaceContainerHigh,
                              child: Icon(
                                Icons.image_not_supported_outlined,
                                size: 18,
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          : NetworkImgLayer(
                              src: url,
                              width: coverHeight * _coverWidthFactor,
                              height: coverHeight,
                              fit: BoxFit.cover,
                              borderRadius: BorderRadius.zero,
                            ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    // 标题顶部对齐、整体再下移 4：与数据库卡片完全一致。
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          bangumiDisplayTitle(item),
                          maxLines: titleLines,
                          overflow: TextOverflow.ellipsis,
                          strutStyle: const StrutStyle(
                            fontSize: _titleFontSize,
                            height: _titleHeight,
                            forceStrutHeight: true,
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: _titleFontSize,
                            height: _titleHeight,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 卡片 / 封面墙共用的点击：进 Bangumi 详情页。
void openBangumiInfo(BuildContext context, BangumiItem item) {
  context.pushNamed('/info/', arguments: item);
}
