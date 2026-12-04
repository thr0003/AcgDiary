import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/utils/anime_season.dart';
import 'package:acg_diary/repositories/collect_repository.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/network/bangumi_acceleration.dart';
import 'package:acg_diary/services/network/automatic_priority.dart';
import 'package:acg_diary/services/network/mirror_source.dart';
import 'package:acg_diary/services/network/network_health.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:mobx/mobx.dart';

part 'timeline_controller.g.dart';

enum TimelineSort { popularity, rating, defaultOrder }

class TimelineController = _TimelineController with _$TimelineController;

abstract class _TimelineController with Store {
  _TimelineController(this._collectRepository);

  final ICollectRepository _collectRepository;

  @observable
  ObservableList<List<BangumiItem>> bangumiCalendar =
      ObservableList<List<BangumiItem>>();

  @readonly
  DateTime _selectedDate = DateTime.now();

  @observable
  bool isLoading = false;

  @observable
  bool isTimeOut = false;

  @observable
  late bool notShowAbandonedBangumis = _collectRepository
      .getTimelineNotShowAbandonedBangumis();

  @observable
  late bool notShowWatchedBangumis = _collectRepository
      .getTimelineNotShowWatchedBangumis();

  @observable
  late bool onlyShowWatchingBangumis = _collectRepository
      .getTimelineOnlyShowWatchingBangumis();

  @readonly
  TimelineSort _sort = TimelineSort.popularity;

  /// 季度时间表接口只有 Kazumi 镜像提供（`/kazumi/v1/calendar/season`），
  /// anibt 没有，所以这里判断的是「能不能用 Kazumi 的季度缓存」。
  bool get _bangumiMirrorEnabled {
    if (MirrorSource.current != MirrorSource.kazumi) return false;
    final mode = BangumiAcceleration.current;
    if (mode == BangumiAcceleration.mirror) return true;
    if (mode != BangumiAcceleration.auto) return false;
    // 自动档：镜像优先，或 ECH 正在冷却时，直接吃镜像的季度缓存。
    return !AutomaticPriority.current.isEchFirst ||
        NetworkHealth.echCoolingDown;
  }

  @action
  Future<void> loadSeason(DateTime date) async {
    if (isLoading) return;
    isLoading = true;
    isTimeOut = false;
    try {
      _selectedDate = date;
      bangumiCalendar.clear();
      if (isSameSeason(date, DateTime.now())) {
        bangumiCalendar.addAll(await BangumiApi.getCalendar());
        isTimeOut = bangumiCalendar.isEmpty;
      } else {
        await _getSchedulesBySeason(date);
        isTimeOut = bangumiCalendar.every((day) => day.isEmpty);
      }
      if (!isTimeOut) changeSort(_sort);
    } catch (error, stackTrace) {
      isTimeOut = true;
      KazumiLogger().e(
        'Timeline: loading season failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      isLoading = false;
    }
  }

  // MobX batches clear/addAll between awaits so observers never see a partial update.
  @action
  Future<void> _getSchedulesBySeason(DateTime date) async {
    final dateRange = AnimeSeason(date).toSeasonStartAndEnd();
    if (_bangumiMirrorEnabled) {
      bangumiCalendar.addAll(
        await BangumiApi.getBangumiMirrorSeasonCalendar(dateRange),
      );
      return;
    }

    const pageCount = 4;
    const limit = 20;
    final resBangumiCalendar = List.generate(7, (_) => <BangumiItem>[]);
    for (var page = 0; page < pageCount; page++) {
      final newList = await BangumiApi.getCalendarBySearch(
        dateRange,
        limit,
        page * limit,
      );
      for (int i = 0; i < resBangumiCalendar.length; ++i) {
        resBangumiCalendar[i].addAll(newList[i]);
      }
      bangumiCalendar.clear();
      bangumiCalendar.addAll(resBangumiCalendar);
    }
  }

  @action
  void changeSort(TimelineSort sort) {
    _sort = sort;
    final Comparator<BangumiItem> compare = switch (sort) {
      TimelineSort.popularity => (a, b) => b.votes.compareTo(a.votes),
      TimelineSort.rating => (a, b) => b.ratingScore.compareTo(a.ratingScore),
      TimelineSort.defaultOrder => (a, b) => a.id.compareTo(b.id),
    };
    final resBangumiCalendar = bangumiCalendar.toList();
    for (final dayList in resBangumiCalendar) {
      dayList.sort(compare);
    }
    bangumiCalendar.clear();
    bangumiCalendar.addAll(resBangumiCalendar);
  }

  @action
  Future<void> setNotShowAbandonedBangumis(bool value) async {
    notShowAbandonedBangumis = value;
    await _collectRepository.updateTimelineNotShowAbandonedBangumis(value);
  }

  @action
  Future<void> setNotShowWatchedBangumis(bool value) async {
    notShowWatchedBangumis = value;
    await _collectRepository.updateTimelineNotShowWatchedBangumis(value);
  }

  @action
  Future<void> setOnlyShowWatchingBangumis(bool value) async {
    onlyShowWatchingBangumis = value;
    await _collectRepository.updateTimelineOnlyShowWatchingBangumis(value);
  }

  Set<int> loadWatchingBangumiIds() => _bangumiIdsOf(AnimeStatus.watching);

  Set<int> loadWatchedBangumiIds() => _bangumiIdsOf(AnimeStatus.watched);

  /// 时间表的「显示范围」按本地档案状态过滤，不再读 Kazumi 旧收藏盒。
  Set<int> _bangumiIdsOf(AnimeStatus status) => LibraryStore.instance
      .queryAnime(status: status)
      .map((entry) => entry.bangumiId)
      .where((id) => id > 0)
      .toSet();

  int get activeFilterCount => [
    onlyShowWatchingBangumis,
    notShowWatchedBangumis,
  ].where((enabled) => enabled).length;

  List<List<BangumiItem>> filterCalendar(Set<int> watchingIds) {
    final watchedIds = notShowWatchedBangumis
        ? loadWatchedBangumiIds()
        : <int>{};
    final onlyWatching = onlyShowWatchingBangumis;
    return List.generate(7, (day) {
      if (day >= bangumiCalendar.length) return <BangumiItem>[];
      return bangumiCalendar[day]
          .where(
            (item) =>
                !watchedIds.contains(item.id) &&
                (!onlyWatching || watchingIds.contains(item.id)),
          )
          .toList();
    });
  }

  @action
  Future<void> clearFilters() async {
    await Future.wait([
      setNotShowWatchedBangumis(false),
      setOnlyShowWatchingBangumis(false),
    ]);
  }
}
