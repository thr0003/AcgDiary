import 'package:flutter/material.dart';

import 'package:acg_diary/bean/card/network_img_layer.dart';
import 'package:acg_diary/bean/widget/cover_wall.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';

/// Bangumi 条目的封面墙格子：年鉴 / 时间表共用。
///
/// 数据库那份数据源是 `AnimeEntry`，直接用 [CoverWallTile]；这里只补上
/// 中文名回退和「没有封面」的占位块，保证两边长得一模一样。
class BangumiCoverTile extends StatelessWidget {
  const BangumiCoverTile({
    super.key,
    required this.item,
    required this.metrics,
    this.onTap,
  });

  final BangumiItem item;
  final CoverWallMetrics metrics;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final nameCn = item.nameCn.trim();
    final url = (item.images['large'] ?? item.images['common'] ?? '').trim();
    return CoverWallTile(
      title: nameCn.isEmpty ? item.name : nameCn,
      coverHeight: metrics.coverHeight,
      onTap: onTap,
      cover: url.isEmpty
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
              width: metrics.cellWidth,
              height: metrics.coverHeight,
              fit: BoxFit.cover,
              borderRadius: BorderRadius.zero,
            ),
    );
  }
}
