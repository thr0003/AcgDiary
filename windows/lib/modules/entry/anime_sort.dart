import 'package:acg_diary/modules/entry/anime_status.dart';

/// 番剧页排序方式。
enum AnimeSort {
  /// 只按状态变更时间排（改回忆/简评/日期都不算）。
  recentlyModified('最近修改'),

  /// 按个人评分排；没评分的永远排在最后（不受升降序影响）。
  rating('评分'),

  /// 按放送日期排。
  airDate('放送'),

  /// 按开看日期排。
  startDate('开看日期'),

  /// 按看完日期排。
  finishDate('看完日期');

  const AnimeSort(this.label);

  final String label;
}

/// 番剧页视图。
enum AnimeView {
  grid('封面墙'),
  list('卡片'),
  detail('详细信息');

  const AnimeView(this.label);

  final String label;

  static AnimeView fromName(String? name) {
    return AnimeView.values.firstWhere(
      (view) => view.name == name,
      orElse: () => AnimeView.grid,
    );
  }
}

/// 番剧页状态筛选，[status] 为 null 表示「全部」。
class AnimeFilter {
  const AnimeFilter(this.status);

  final AnimeStatus? status;

  String get label => status?.label ?? '全部';
}
