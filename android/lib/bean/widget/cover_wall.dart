import 'package:flutter/material.dart';

/// 封面墙的网格度量：数据库 / 年鉴 / 时间表共用同一套参数。
///
/// 列数按 168 的目标列宽切，但**保底三列**——手机竖屏（可用宽约 328）只有
/// 1.9 个 168，不保底就会掉成两列，三端看起来就不统一了。
class CoverWallMetrics {
  const CoverWallMetrics({required this.columns, required this.cellWidth});

  /// 封面固定按 158 × 245 的比例（≈0.645）在格宽下等比缩放。
  static const double coverRatio = 245 / 158;

  /// 封面下方：间距 6 + 两行标题 31 + 底部余量 10。
  static const double textBlock = 47;

  static const double crossSpacing = 12;
  static const double mainSpacing = 14;
  static const int minColumns = 3;
  static const int maxColumns = 8;
  static const double targetCellWidth = 168;

  final int columns;
  final double cellWidth;

  double get coverHeight => cellWidth * coverRatio;
  double get mainAxisExtent => coverHeight + textBlock;

  /// [usableWidth] 是**已扣掉左右内边距**的可用宽度。
  factory CoverWallMetrics.of(double usableWidth) {
    final columns = (usableWidth / targetCellWidth)
        .floor()
        .clamp(minColumns, maxColumns);
    final cellWidth = (usableWidth - crossSpacing * (columns - 1)) / columns;
    return CoverWallMetrics(columns: columns, cellWidth: cellWidth);
  }
}

/// 封面墙的一格：封面 + 两行标题，点击反馈是圆角矩形。
class CoverWallTile extends StatelessWidget {
  const CoverWallTile({
    super.key,
    required this.title,
    required this.cover,
    required this.coverHeight,
    this.onTap,
  });

  final String title;
  final Widget cover;
  final double coverHeight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: coverHeight,
              width: double.infinity,
              child: cover,
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 独立滚动的封面墙（数据库、年鉴用）。
class CoverWall extends StatelessWidget {
  const CoverWall({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 96),
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index, CoverWallMetrics metrics)
  itemBuilder;

  /// 传了就用同一个控制器，方便调用方记住 / 恢复滚动位置。
  final ScrollController? controller;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final metrics = CoverWallMetrics.of(
          constraints.maxWidth - padding.horizontal,
        );
        return GridView.builder(
          controller: controller,
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: metrics.columns,
            mainAxisSpacing: CoverWallMetrics.mainSpacing,
            crossAxisSpacing: CoverWallMetrics.crossSpacing,
            mainAxisExtent: metrics.mainAxisExtent,
          ),
          itemCount: itemCount,
          itemBuilder: (context, index) => itemBuilder(context, index, metrics),
        );
      },
    );
  }
}

/// 拼进 CustomScrollView 的封面墙（时间表的按星期分页用）。
class SliverCoverWall extends StatelessWidget {
  const SliverCoverWall({
    super.key,
    required this.metrics,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = EdgeInsets.zero,
  });

  final CoverWallMetrics metrics;
  final int itemCount;
  final Widget Function(BuildContext context, int index, CoverWallMetrics metrics)
  itemBuilder;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: padding,
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: metrics.columns,
          mainAxisSpacing: CoverWallMetrics.mainSpacing,
          crossAxisSpacing: CoverWallMetrics.crossSpacing,
          mainAxisExtent: metrics.mainAxisExtent,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => itemBuilder(context, index, metrics),
          childCount: itemCount,
        ),
      ),
    );
  }
}
