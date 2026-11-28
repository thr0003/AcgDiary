import 'package:flutter/material.dart';

import 'package:acg_diary/bean/card/network_img_layer.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';

/// 2:1 卡片（左竖版封面 + 右标题），与数据库「卡片」视图同一套尺寸规则。
/// 时间表 / 年鉴切成「卡片」时用它；封面墙那份在 [bangumi_cover_tile.dart]。
class BangumiCardMetrics {
  const BangumiCardMetrics({required this.columns, required this.cardWidth});

  static const double gap = 10;
  static const double minCardWidth = 200;

  /// [usableWidth] 是**已扣掉左右内边距**的可用宽度。
  factory BangumiCardMetrics.of(
    double usableWidth, {
    bool phonePortrait = false,
  }) {
    final avail = usableWidth.clamp(0.0, double.infinity);
    final columns = phonePortrait
        ? 2
        : ((avail + gap) / (minCardWidth + gap)).floor().clamp(2, 12);
    final cardWidth = (avail - gap * (columns - 1)) / columns;
    return BangumiCardMetrics(
      columns: columns,
      cardWidth: cardWidth < 1 ? 1.0 : cardWidth,
    );
  }

  final int columns;
  final double cardWidth;

  double get cardHeight => cardWidth / 2;
}

class BangumiCardTile extends StatelessWidget {
  const BangumiCardTile({super.key, required this.item, this.onTap});

  final BangumiItem item;
  final VoidCallback? onTap;

  static const double _titleFontSize = 12;
  static const double _titleHeight = 1.3;
  static const double _titleLineBox = _titleFontSize * _titleHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nameCn = item.nameCn.trim();
    final url = (item.images['large'] ?? item.images['common'] ?? '').trim();
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final coverHeight = (constraints.maxHeight - 16).clamp(
              0.0,
              double.infinity,
            );
            final titleLines = (coverHeight / _titleLineBox).floor().clamp(1, 3);
            return Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: coverHeight * 2 / 3,
                      child: url.isEmpty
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
                              width: coverHeight * 2 / 3,
                              height: coverHeight,
                              fit: BoxFit.cover,
                              borderRadius: BorderRadius.zero,
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Text(
                        nameCn.isEmpty ? item.name : nameCn,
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
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
