import 'package:flutter/material.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/widget/collect_button.dart';
import 'package:acg_diary/utils/constants.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/bean/card/network_img_layer.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:skeletonizer/skeletonizer.dart';

// 视频卡片 - 水平布局
class BangumiInfoCardV extends StatefulWidget {
  const BangumiInfoCardV({
    super.key,
    required this.bangumiItem,
    required this.isLoading,
    required this.showRating,
    this.showActions = true,
  });

  final BangumiItem bangumiItem;
  final bool isLoading;
  final bool showRating;

  /// 底部的追番按钮和「跳转到数据库编辑」。
  /// 数据库详情页自己就是编辑页，不需要这两个入口，传 false 只留信息部分。
  final bool showActions;

  @override
  State<BangumiInfoCardV> createState() => _BangumiInfoCardVState();
}

class _BangumiInfoCardVState extends State<BangumiInfoCardV> {
  int touchedIndex = -1;

  Widget get voteBarChart {
    return Flexible(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('  评分透视:'),
          SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 2,
            child: BarChart(
              duration: Duration(milliseconds: 80),
              BarChartData(
                // alignment: BarChartAlignment.spaceEvenly,
                borderData: FlBorderData(show: false),
                gridData: FlGridData(show: false),
                barTouchData: BarTouchData(
                  touchCallback: (FlTouchEvent event, barTouchResponse) {
                    setState(() {
                      if (!event.isInterestedForInteractions ||
                          barTouchResponse == null ||
                          barTouchResponse.spot == null) {
                        touchedIndex = -1;
                        return;
                      }
                      touchedIndex =
                          barTouchResponse.spot!.touchedBarGroupIndex;
                    });
                  },
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) =>
                        Theme.of(context).colorScheme.inverseSurface,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      var percentage =
                          widget.bangumiItem.votesCount[groupIndex] /
                          widget.bangumiItem.votes *
                          100;
                      return BarTooltipItem(
                        '${percentage.toStringAsFixed(2)}% (${widget.bangumiItem.votesCount[groupIndex]}人)',
                        TextStyle(
                          color: Theme.of(context).colorScheme.onInverseSurface,
                        ),
                      );
                    },
                  ),
                ),
                barGroups: List<BarChartGroupData>.generate(
                  10,
                  (i) => BarChartGroupData(
                    x: i + 1,
                    barRods: [
                      BarChartRodData(
                        toY: widget.bangumiItem.votesCount[i].toDouble(),
                        color: touchedIndex == i
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).disabledColor,
                        width: 20,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(5),
                        ),
                      ),
                    ],
                    // showingTooltipIndicators: [0],
                  ),
                ),
                titlesData: FlTitlesData(
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 30,
                      getTitlesWidget: (value, meta) => SideTitleWidget(
                        meta: meta,
                        space: 10,
                        child: Text(value.toInt().toString()),
                      ),
                    ),
                  ),
                  topTitles: const AxisTitles(),
                  leftTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 300,
      constraints: BoxConstraints(maxWidth: 950),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.bangumiItem.nameCn == ''
                ? widget.bangumiItem.name
                : (widget.bangumiItem.nameCn),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: 0.65,
                    child: LayoutBuilder(
                      builder: (context, boxConstraints) {
                        final double maxWidth = boxConstraints.maxWidth;
                        final double maxHeight = boxConstraints.maxHeight;
                        return Hero(
                          transitionOnUserGestures: true,
                          flightShuttleBuilder:
                              NetworkImgLayer.heroFlightShuttleBuilder,
                          tag: widget.bangumiItem.id,
                          child: NetworkImgLayer(
                            src: widget.bangumiItem.images['large'] ?? '',
                            width: maxWidth,
                            height: maxHeight,
                            fadeInDuration: const Duration(milliseconds: 0),
                            fadeOutDuration: const Duration(milliseconds: 0),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SizedBox(width: 16),
                Flexible(
                  // 右列宽度和左侧封面各占一半，封面按 3:4 排。把右列高度收到
                  // 封面高度，底部按钮的下沿才能和封面下沿齐平；卡片高度是写死的，
                  // 不这样收就会封面下面空一截、按钮却压到卡片底。
                  child: LayoutBuilder(
                    builder: (context, colBox) {
                      final coverHeight = (colBox.maxWidth / 0.65)
                          .clamp(0.0, colBox.maxHeight)
                          .toDouble();
                      return SizedBox(
                        height: coverHeight,
                        child: Skeletonizer(
                          enabled: widget.isLoading,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Shrink under large system font so the collect button
                              // stays inside the fixed-height card.
                              Flexible(
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.topLeft,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('放送开始:'),
                                        Text(
                                          widget.bangumiItem.airDate == ''
                                              ? '2000-11-11' // Skeleton Loader 占位符
                                              : widget.bangumiItem.airDate,
                                          style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.bold,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                          ),
                                        ),
                                        SizedBox(height: 8),
                                        Text(
                                          widget.showRating
                                              ? '${widget.bangumiItem.votes} 人评分:'
                                              : '*** 人评分:',
                                        ),
                                        if (widget.isLoading)
                                          // Skeleton Loader 占位符
                                          Text(
                                            '10.0 ********',
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.bold,
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                            ),
                                          ),
                                        if (!widget.isLoading)
                                          Row(
                                            children: [
                                              Text(
                                                widget.showRating
                                                    ? '${widget.bangumiItem.ratingScore}'
                                                    : '***',
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.bold,
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.primary,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              RatingBarIndicator(
                                                itemCount: 5,
                                                rating: widget.showRating
                                                    ? widget.bangumiItem.ratingScore
                                                              .toDouble() /
                                                          2
                                                    : 0,
                                                itemBuilder: (context, index) => Icon(
                                                  Icons.star_rounded,
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.primary,
                                                ),
                                                itemSize: 20.0,
                                              ),
                                            ],
                                          ),
                                        SizedBox(height: 8),
                                        Text('Bangumi Ranked:'),
                                        Text(
                                          widget.showRating
                                              ? '#${widget.bangumiItem.rank}'
                                              : '***',
                                          style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.bold,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              // 手机上右侧这一列只有 150 上下，横排两个按钮会被
                              // FittedBox 缩得又小又挤；改成上下堆叠、各占满列宽，
                              // 高度和字号都能给足。
                              //
                              // 高度写死两行（40 + 8 + 40）：未入库时只有一个按钮，
                              // 若让它按内容收缩，上面那栏信息能分到的高度就多出 48，
                              // FittedBox 会把它放大一档 —— 入库前后字号就会跳一下。
                              // 固定后两种状态都按两行算，按钮也始终贴着底部。
                              //
                              // 数据库详情页复用这张卡时传 showActions: false，
                              // 它自己就是编辑页，不需要追番和跳转入口。
                              if (widget.showActions)
                                SizedBox(
                                  width: double.infinity,
                                  height: 88,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      SizedBox(
                                        height: 40,
                                        child: CollectButton.extend(
                                          bangumiItem: widget.bangumiItem,
                                        ),
                                      ),
                                      // 已入库的番剧才多出这个入口。
                                      _JumpToLibraryButton(
                                        bangumiId: widget.bangumiItem.id,
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (widget.showRating &&
                    MediaQuery.sizeOf(context).width >=
                        LayoutBreakpoint.compact['width']! &&
                    !widget.isLoading)
                  voteBarChart,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 追番按钮下方的「跳转到数据库编辑」：只在当前番剧已入库时出现。
class _JumpToLibraryButton extends StatelessWidget {
  const _JumpToLibraryButton({required this.bangumiId});

  final int bangumiId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: LibraryStore.instance,
      builder: (context, _) {
        final entry = LibraryStore.instance.animeByBangumiId(bangumiId);
        if (entry == null) return const SizedBox.shrink();
        return Padding(
          // 上面那个按钮自己占满一行，这里只补两行之间的间距。
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            height: 40,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                // 字号跟着上面那个 CollectButton 走（FilledButton 默认的
                // labelLarge），别单独写小一号，否则两个按钮一眼就能看出字不一样大。
                padding: const EdgeInsets.symmetric(horizontal: 6),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => context.pushNamed(
                '/animeDetail/',
                arguments: AnimeDetailArgs(key: entry.key),
              ),
              icon: const Icon(Icons.storage_outlined, size: 18),
              label: const Text('跳转到数据库编辑'),
            ),
          ),
        );
      },
    );
  }
}
