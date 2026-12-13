import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_plan.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/entry/anime_sort.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/modules/entry/review_bubble.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/utils/kf_date.dart';
import 'package:acg_diary/utils/status_date_fill.dart';

/// 档案 + 日记的本地库。
///
/// 内存镜像 + Hive 写穿：界面用 [ListenableBuilder] 监听即可，
/// 不需要额外的状态管理库。
class LibraryStore extends ChangeNotifier {
  LibraryStore._();

  static final LibraryStore instance = LibraryStore._();

  static const animeBoxName = 'kf_anime_entries';
  static const planBoxName = 'kf_anime_plans';
  static const diaryBoxName = 'kf_diary_entries';
  static const backupFormat = 'kanfan-riji';
  static const backupVersion = 1;

  Box<AnimeEntry>? _animeBox;
  Box<AnimePlan>? _planBox;
  Box<DiaryEntry>? _diaryBox;

  final Map<String, AnimeEntry> _anime = {};
  final Map<String, AnimePlan> _plans = {};
  final Map<String, DiaryEntry> _diaries = {};

  bool _initialized = false;

  bool get isReady => _initialized;

  Future<void> init() async {
    if (_initialized) return;
    try {
      if (!Hive.isAdapterRegistered(100)) {
        Hive.registerAdapter(AnimeEntryAdapter());
      }
      if (!Hive.isAdapterRegistered(101)) {
        Hive.registerAdapter(DiaryEntryAdapter());
      }
      if (!Hive.isAdapterRegistered(102)) {
        Hive.registerAdapter(ReviewBubbleAdapter());
      }
      if (!Hive.isAdapterRegistered(103)) {
        Hive.registerAdapter(AnimePlanAdapter());
      }
      _animeBox = await Hive.openBox<AnimeEntry>(animeBoxName);
      _planBox = await Hive.openBox<AnimePlan>(planBoxName);
      _diaryBox = await Hive.openBox<DiaryEntry>(diaryBoxName);
      _anime
        ..clear()
        ..addAll({for (final e in _animeBox!.values) e.key: e});
      _plans
        ..clear()
        ..addAll({for (final p in _planBox!.values) p.id: p});
      _diaries
        ..clear()
        ..addAll({for (final e in _diaryBox!.values) e.id: e});
      _initialized = true;
      _coverIndexDirty = true;
      await _migrateLegacyReviews();
      await _migrateLegacyDiaryAnimeKeys();
      await _migrateLegacyApproxDates();
    } catch (e) {
      KazumiLogger().e('Library: 打开本地库失败', error: e);
      _initialized = true;
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- 番剧

  /// 旧版本把简评 / 回忆存成两个纯文本字段，这里一次性迁移成第一条气泡。
  ///
  /// 只读迁移、不刷新 `updatedAt` / `statusUpdatedAt`，排序不会被打乱。
  Future<void> _migrateLegacyReviews() async {
    final targets = _anime.values.where((entry) => entry.hasLegacyReview);
    if (targets.isEmpty) return;
    var migrated = 0;
    for (final entry in targets.toList()) {
      final parts = <String>[
        if (entry.shortReview.trim().isNotEmpty) entry.shortReview.trim(),
        if (entry.memory.trim().isNotEmpty) entry.memory.trim(),
      ];
      if (parts.isEmpty) continue;
      final stamp = entry.updatedAt != 0
          ? entry.updatedAt
          : (entry.createdAt != 0
                ? entry.createdAt
                : DateTime.now().millisecondsSinceEpoch);
      final bubble = ReviewBubble(
        id: '$stamp',
        date: formatYmd(DateTime.fromMillisecondsSinceEpoch(stamp)),
        text: parts.join('\n\n'),
      );
      final updated = entry.copyWith(reviews: [bubble]);
      _anime[updated.key] = updated;
      try {
        await _animeBox?.put(updated.key, updated);
        migrated++;
      } catch (e) {
        KazumiLogger().e('Library: 迁移旧简评失败', error: e);
      }
    }
    if (migrated > 0) {
      KazumiLogger().i('Library: 已把 $migrated 条旧简评迁移成气泡');
    }
  }

  /// 旧日记只有单个 `animeKey`，补进新的 `animeKeys` 列表第一项。
  Future<void> _migrateLegacyDiaryAnimeKeys() async {
    var migrated = 0;
    for (final diary in _diaries.values.toList()) {
      if (diary.animeKeys.isNotEmpty) continue;
      if (diary.animeKey.isEmpty) continue;
      final updated = diary.copyWith(animeKeys: [diary.animeKey]);
      _diaries[updated.id] = updated;
      try {
        await _diaryBox?.put(updated.id, updated);
        migrated++;
      } catch (e) {
        KazumiLogger().e('Library: 迁移日记番剧关联失败', error: e);
      }
    }
    if (migrated > 0) {
      KazumiLogger().i('Library: 已迁移 $migrated 篇日记的番剧关联');
    }
  }

  /// 旧版本一条「记不清了」会把同一个日期同时写进开始看和看完；
  /// 现在两边各存一组，这里把老数据补成「两个都模糊」，观感与升级前一致。
  ///
  /// 用设置里的标记保证只跑一次：用户之后手动只保留一边，不会被迁回去。
  Future<void> _migrateLegacyApproxDates() async {
    if (GStorage.getSetting(AppSettings.approxDatesSplitMigrated)) return;
    final targets =
        _anime.values.where((entry) => entry.hasLegacySharedApprox).toList();
    if (targets.isEmpty) {
      await GStorage.putSetting(AppSettings.approxDatesSplitMigrated, true);
      return;
    }
    var migrated = 0;
    for (final entry in targets) {
      final updated = entry.copyWith(
        finishApproxYear: entry.approxYear,
        finishApproxMonth: entry.approxMonth,
        finishApproxDay: entry.approxDay,
      );
      _anime[updated.key] = updated;
      try {
        await _animeBox?.put(updated.key, updated);
        migrated++;
      } catch (e) {
        KazumiLogger().e('Library: 拆分模糊日期失败', error: e);
      }
    }
    if (migrated > 0) {
      KazumiLogger().i('Library: 已把 $migrated 条模糊日期拆成开始看 / 看完两组');
    }
    await GStorage.putSetting(AppSettings.approxDatesSplitMigrated, true);
  }

  List<AnimeEntry> get allAnime => _anime.values.toList();

  AnimeEntry? animeByKey(String? key) {
    if (key == null || key.isEmpty) return null;
    return _anime[key];
  }

  AnimeEntry? animeByBangumiId(int? id) {
    if (id == null || id <= 0) return null;
    for (final entry in _anime.values) {
      if (entry.bangumiId == id) return entry;
    }
    return null;
  }

  int countOf(AnimeStatus status) =>
      _anime.values.where((entry) => entry.status == status).length;

  /// 按状态 + 关键词筛选并排序。
  ///
  /// [ascending] 对所有排序方式统一生效：true = 由早到晚 / A→Z，false = 反过来。
  List<AnimeEntry> queryAnime({
    AnimeStatus? status,
    String keyword = '',
    AnimeSort sort = AnimeSort.recentlyModified,
    bool ascending = true,
    Set<String> personalTags = const {},
    bool matchAllPersonalTags = false,
  }) {
    final list = _anime.values
        .where((entry) => status == null || entry.status == status)
        .where((entry) => entry.matches(keyword))
        .where(
          (entry) =>
              _matchesPersonalTags(entry, personalTags, matchAllPersonalTags),
        )
        .toList();
    list.sort((a, b) => _compareAnime(a, b, sort, ascending));
    return list;
  }

  bool _matchesPersonalTags(AnimeEntry entry, Set<String> tags, bool matchAll) {
    if (tags.isEmpty) return true;
    final own = entry.personalTags.map((tag) => tag.toLowerCase()).toSet();
    final wanted = tags.map((tag) => tag.toLowerCase());
    return matchAll ? wanted.every(own.contains) : wanted.any(own.contains);
  }

  /// 所有档案上用过的个人标签及使用次数，按次数降序、同次数按名称排。
  List<({String tag, int count})> get personalTagUsage {
    final usage = <String, ({String tag, int count})>{};
    for (final entry in _anime.values) {
      for (final raw in entry.personalTags) {
        final tag = raw.trim();
        if (tag.isEmpty) continue;
        final key = tag.toLowerCase();
        final previous = usage[key];
        usage[key] = (
          tag: previous?.tag ?? tag,
          count: (previous?.count ?? 0) + 1,
        );
      }
    }
    final list = usage.values.toList()
      ..sort((a, b) {
        final byCount = b.count.compareTo(a.count);
        return byCount != 0 ? byCount : a.tag.compareTo(b.tag);
      });
    return list;
  }

  int _compareAnime(
    AnimeEntry a,
    AnimeEntry b,
    AnimeSort sort,
    bool ascending,
  ) {
    int primary;
    switch (sort) {
      case AnimeSort.recentlyModified:
        primary = a.statusUpdatedAt.compareTo(b.statusUpdatedAt);
        if (!ascending) primary = -primary;
      case AnimeSort.rating:
        // 评分用「个人评分」（-1 = 没评分）。没评分的永远排在最后，
        // **不跟着升降序翻** —— 让它跟着翻的话，升序会把一堆「未评分」
        // 顶到最前面，等于把排序结果吃掉。
        final aRated = a.personalRating >= 0;
        final bRated = b.personalRating >= 0;
        if (!aRated && !bRated) {
          primary = 0;
        } else if (!aRated) {
          primary = 1;
        } else if (!bRated) {
          primary = -1;
        } else {
          primary = a.personalRating.compareTo(b.personalRating);
          if (!ascending) primary = -primary;
        }
      case AnimeSort.airDate:
        primary = _compareDateString(a.airDate, b.airDate, ascending);
      case AnimeSort.startDate:
        primary = _compareDateString(a.startDate, b.startDate, ascending);
      case AnimeSort.finishDate:
        primary = _compareDateString(a.finishDate, b.finishDate, ascending);
    }
    if (primary != 0) return primary;
    // 次级排序：标题，保证顺序稳定（跟着升降序一起翻）。
    final byTitle = a.displayTitle.compareTo(b.displayTitle);
    return ascending ? byTitle : -byTitle;
  }

  /// 空值永远排在最后；其余按 [ascending] 决定早晚。
  int _compareDateString(String a, String b, bool ascending) {
    if (a.isEmpty && b.isEmpty) return 0;
    if (a.isEmpty) return 1;
    if (b.isEmpty) return -1;
    return ascending ? a.compareTo(b) : b.compareTo(a);
  }

  /// 新增或覆盖一条档案。
  ///
  /// [statusUpdatedAt] 只在这里按「状态是否变化」决定是否刷新，
  /// 其它字段的修改只动 [AnimeEntry.updatedAt]。
  Future<AnimeEntry> saveAnime(AnimeEntry entry) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final previous = _anime[entry.key];
    var statusUpdatedAt = entry.statusUpdatedAt;
    if (previous == null) {
      if (statusUpdatedAt == 0) statusUpdatedAt = now;
    } else if (previous.status != entry.status) {
      statusUpdatedAt = now;
    } else if (statusUpdatedAt == 0) {
      statusUpdatedAt = previous.statusUpdatedAt;
    }
    final saved = entry.copyWith(
      createdAt: entry.createdAt == 0 ? now : entry.createdAt,
      updatedAt: now,
      statusUpdatedAt: statusUpdatedAt,
    );
    _anime[saved.key] = saved;
    _coverIndexDirty = true;
    try {
      await _animeBox?.put(saved.key, saved);
    } catch (e) {
      KazumiLogger().e('Library: 保存番剧失败', error: e);
    }
    notifyListeners();
    return saved;
  }

  /// 把内存里的档案强制落盘。批量导入后调用，避免异常退出丢数据。
  Future<void> flushAnime() async {
    try {
      await _animeBox?.flush();
    } catch (e) {
      KazumiLogger().e('Library: 刷新番剧盒子失败', error: e);
    }
  }

  // ------------------------------------------------------- 封面本地副本

  final Map<String, List<String>> _coverIndex = <String, List<String>>{};
  bool _coverIndexDirty = true;

  /// 某个封面地址属于库里的哪些档案。
  ///
  /// 懒建索引：只在封面首次显示时查一次，之后是 O(1)。搜索页里那些没入库的
  /// 封面会返回空列表，交给调用方跳过。
  List<String> animeKeysForCover(String coverUrl) {
    final trimmed = coverUrl.trim();
    if (trimmed.isEmpty) return const <String>[];
    if (_coverIndexDirty) {
      _coverIndex.clear();
      for (final entry in _anime.values) {
        final url = entry.coverUrl.trim();
        if (url.isEmpty) continue;
        (_coverIndex[url] ??= <String>[]).add(entry.key);
      }
      _coverIndexDirty = false;
    }
    return _coverIndex[trimmed] ?? const <String>[];
  }

  /// 这部档案是否已经有可用的本地封面副本。
  bool hasLocalCover(String key) =>
      CoverPaths.resolve(_anime[key]?.coverLocalPath ?? '') != null;

  /// 只写封面副本的文件名，**不动任何时间戳**。
  ///
  /// 显示路径里调用（封面刚下载完），所以也不 `notifyListeners`：当前帧用的
  /// 还是网络图，下次重建自然走本地文件；发通知会让整页每张封面重建一遍。
  Future<void> setAnimeCoverLocalPath(String key, String fileName) async {
    final entry = _anime[key];
    if (entry == null) return;
    if (entry.coverLocalPath.trim() == fileName) return;
    final updated = entry.copyWith(coverLocalPath: fileName);
    _anime[key] = updated;
    try {
      await _animeBox?.put(key, updated);
    } catch (e) {
      KazumiLogger().e('Library: 写回封面副本失败', error: e);
    }
  }

  /// 清掉所有档案的封面副本引用（关闭开关后清除缓存时调用）。
  Future<int> clearAnimeCoverLocalPaths() async {
    var count = 0;
    for (final entry in _anime.values.toList()) {
      if (entry.coverLocalPath.trim().isEmpty) continue;
      final updated = entry.copyWith(coverLocalPath: '');
      _anime[entry.key] = updated;
      try {
        await _animeBox?.put(entry.key, updated);
      } catch (e) {
        KazumiLogger().e('Library: 清除封面副本引用失败', error: e);
      }
      count++;
    }
    if (count > 0) notifyListeners();
    return count;
  }

  /// 只改状态：同时刷新 statusUpdatedAt。
  Future<void> setAnimeStatus(String key, AnimeStatus status) async {
    final entry = _anime[key];
    if (entry == null || entry.status == status) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final dates = autoFillEntryDatesOnStatusChange(entry, status);
    final updated = entry.copyWith(
      status: status,
      startDate: dates.startDate,
      finishDate: dates.finishDate,
      updatedAt: now,
      statusUpdatedAt: now,
    );
    _anime[key] = updated;
    try {
      await _animeBox?.put(key, updated);
    } catch (e) {
      KazumiLogger().e('Library: 修改状态失败', error: e);
    }
    notifyListeners();
  }

  /// 用 Bangumi 的最新客观信息覆盖这条档案：`key` 与我的记录都不动。
  ///
  /// 计划表、日记、备份都按 `key` 引用档案，所以 key 保持不变；客观字段整体覆盖，
  /// 本地封面副本清掉改回网络地址。
  ///
  /// 传入条目就是当前这条（[BangumiItem.id] 与 `bangumiId` 相同）时按「刷新」处理：
  /// 空值不覆盖已有内容，本地封面副本也保留 —— 用来修导入时只带了名字、封面 / 简介全空的空壳档案。
  /// 换绑（不同 ID）分支仅在实现层保留，界面入口已于 2026-12-06 并入「刷新信息」。
  Future<AnimeEntry?> remapAnime(String key, BangumiItem item) async {
    final entry = _anime[key];
    if (entry == null) return null;
    final refresh = item.id == entry.bangumiId;
    final newCover = (item.images['large'] ?? item.images['common'] ?? '')
        .trim();
    String merge(String incoming, String current) =>
        refresh && incoming.trim().isEmpty ? current : incoming;
    final nameCn = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
    final updated = entry.copyWith(
      bangumiId: item.id,
      titleCn: merge(nameCn, entry.titleCn),
      titleOriginal: merge(item.name, entry.titleOriginal),
      coverUrl: merge(newCover, entry.coverUrl),
      coverLocalPath: refresh ? entry.coverLocalPath : '',
      airDate: merge(item.airDate, entry.airDate),
      airWeekday: refresh && item.airWeekday == 0
          ? entry.airWeekday
          : item.airWeekday,
      score: refresh && item.ratingScore == 0 ? entry.score : item.ratingScore,
      votes: refresh && item.votes == 0 ? entry.votes : item.votes,
      votesCount: refresh && item.votesCount.isEmpty
          ? entry.votesCount
          : List<int>.from(item.votesCount),
      rank: refresh && item.rank == 0 ? entry.rank : item.rank,
      summary: merge(item.summary, entry.summary),
      tags: refresh && item.tags.isEmpty
          ? entry.tags
          : [for (final tag in item.tags) tag.name],
      aliases: refresh && item.alias.isEmpty
          ? entry.aliases
          : List<String>.from(item.alias),
      info: merge(item.info, entry.info),
      source: 'bangumi',
    );
    return saveAnime(updated);
  }

  Future<void> deleteAnime(String key) async {
    if (!_anime.containsKey(key)) return;
    _anime.remove(key);
    _coverIndexDirty = true;
    try {
      await _animeBox?.delete(key);
    } catch (e) {
      KazumiLogger().e('Library: 删除番剧失败', error: e);
    }
    // 解除日记关联，日记本身保留。
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final diary in _diaries.values.toList()) {
      if (diary.linkedAnimeKeys.contains(key)) {
        final remaining = diary.linkedAnimeKeys
            .where((item) => item != key)
            .toList();
        final updated = diary.copyWith(
          animeKeys: remaining,
          animeKey: remaining.isEmpty ? '' : remaining.first,
          updatedAt: now,
        );
        _diaries[updated.id] = updated;
        await _diaryBox?.put(updated.id, updated);
      }
    }
    // 计划里只存引用，档案没了就把对应项一起摘掉。
    for (final plan in _plans.values.toList()) {
      if (!plan.contains(key)) continue;
      final updated = plan.copyWith(
        entryKeys: plan.entryKeys.where((item) => item != key).toList(),
        updatedAt: now,
      );
      _plans[updated.id] = updated;
      await _planBox?.put(updated.id, updated);
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- 计划

  List<AnimePlan> get allPlans {
    final list = _plans.values.toList()
      ..sort((a, b) {
        final byOrder = b.sortOrder.compareTo(a.sortOrder);
        if (byOrder != 0) return byOrder;
        return b.createdAt.compareTo(a.createdAt);
      });
    return list;
  }

  AnimePlan? planById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _plans[id];
  }

  Future<AnimePlan> createPlan(String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final maxOrder = _plans.values.fold<int>(
      0,
      (max, plan) => plan.sortOrder > max ? plan.sortOrder : max,
    );
    final plan = AnimePlan(
      id: 'plan-$now',
      name: name.trim(),
      createdAt: now,
      updatedAt: now,
      sortOrder: maxOrder + 1,
    );
    _plans[plan.id] = plan;
    try {
      await _planBox?.put(plan.id, plan);
    } catch (e) {
      KazumiLogger().e('Library: 新建计划失败', error: e);
    }
    notifyListeners();
    return plan;
  }

  Future<void> renamePlan(String id, String name) async {
    final plan = _plans[id];
    if (plan == null) return;
    final updated = plan.copyWith(
      name: name.trim(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _plans[id] = updated;
    try {
      await _planBox?.put(id, updated);
    } catch (e) {
      KazumiLogger().e('Library: 重命名计划失败', error: e);
    }
    notifyListeners();
  }

  Future<void> deletePlan(String id) async {
    if (!_plans.containsKey(id)) return;
    _plans.remove(id);
    try {
      await _planBox?.delete(id);
    } catch (e) {
      KazumiLogger().e('Library: 删除计划失败', error: e);
    }
    notifyListeners();
  }

  /// 追加到计划末尾；[prepend] 为真时插到最前，供倒序视图让新条目仍显示在底部。
  /// 已经在计划里则返回 false。
  Future<bool> addAnimeToPlan(
    String planId,
    String entryKey, {
    bool prepend = false,
  }) async {
    final plan = _plans[planId];
    if (plan == null || plan.contains(entryKey)) return false;
    final updated = plan.copyWith(
      entryKeys: prepend
          ? <String>[entryKey, ...plan.entryKeys]
          : <String>[...plan.entryKeys, entryKey],
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _plans[planId] = updated;
    try {
      await _planBox?.put(planId, updated);
    } catch (e) {
      KazumiLogger().e('Library: 添加计划番剧失败', error: e);
    }
    notifyListeners();
    return true;
  }

  Future<void> removeAnimeFromPlan(String planId, String entryKey) async {
    final plan = _plans[planId];
    if (plan == null || !plan.contains(entryKey)) return;
    final updated = plan.copyWith(
      entryKeys: plan.entryKeys.where((item) => item != entryKey).toList(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _plans[planId] = updated;
    try {
      await _planBox?.put(planId, updated);
    } catch (e) {
      KazumiLogger().e('Library: 移除计划番剧失败', error: e);
    }
    notifyListeners();
  }

  /// 按界面上的显示顺序（第一项在最上）重写计划的 [AnimePlan.sortOrder]。
  Future<void> reorderPlans(List<String> idsInDisplayOrder) async {
    final total = idsInDisplayOrder.length;
    final changed = <AnimePlan>[];
    for (var i = 0; i < total; i++) {
      final plan = _plans[idsInDisplayOrder[i]];
      if (plan == null) continue;
      final order = total - i;
      if (plan.sortOrder == order) continue;
      final updated = plan.copyWith(sortOrder: order);
      _plans[updated.id] = updated;
      changed.add(updated);
    }
    for (final plan in changed) {
      try {
        await _planBox?.put(plan.id, plan);
      } catch (e) {
        KazumiLogger().e('Library: 保存计划排序失败', error: e);
      }
    }
    if (changed.isNotEmpty) notifyListeners();
  }

  Future<void> reorderPlanEntries(String planId, List<String> entryKeys) async {
    final plan = _plans[planId];
    if (plan == null) return;
    final updated = plan.copyWith(
      entryKeys: List<String>.of(entryKeys),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _plans[planId] = updated;
    try {
      await _planBox?.put(planId, updated);
    } catch (e) {
      KazumiLogger().e('Library: 保存计划顺序失败', error: e);
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- 日记

  List<DiaryEntry> get allDiaries => _diaries.values.toList();

  DiaryEntry? diaryById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _diaries[id];
  }

  List<DiaryEntry> diariesOf(String animeKey) {
    if (animeKey.isEmpty) return const [];
    final list =
        _diaries.values
            .where((diary) => diary.linkedAnimeKeys.contains(animeKey))
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    return list;
  }

  /// 写过日记的日期集合（`yyyy-MM-dd`），供日历打点。
  Set<String> get diaryDates =>
      _diaries.values.map((diary) => diary.date).toSet();

  /// 按日期排序（默认最新在前）或按修改时间排序。
  List<DiaryEntry> queryDiaries({bool byDate = true, String keyword = ''}) {
    final list = _diaries.values
        .where((diary) => diary.matches(keyword))
        .toList();
    list.sort((a, b) {
      final primary = byDate
          ? b.date.compareTo(a.date)
          : b.updatedAt.compareTo(a.updatedAt);
      if (primary != 0) return primary;
      return b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  Future<DiaryEntry> saveDiary(DiaryEntry diary) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = diary.copyWith(
      createdAt: diary.createdAt == 0 ? now : diary.createdAt,
      updatedAt: now,
    );
    _diaries[saved.id] = saved;
    try {
      await _diaryBox?.put(saved.id, saved);
    } catch (e) {
      KazumiLogger().e('Library: 保存日记失败', error: e);
    }
    notifyListeners();
    return saved;
  }

  Future<void> deleteDiary(String id) async {
    if (!_diaries.containsKey(id)) return;
    _diaries.remove(id);
    try {
      await _diaryBox?.delete(id);
    } catch (e) {
      KazumiLogger().e('Library: 删除日记失败', error: e);
    }
    notifyListeners();
  }

  // ------------------------------------------------------- 备份 / 同步

  Map<String, dynamic> exportMap() {
    final anime = _anime.values.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final diaries = _diaries.values.toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final plans = _plans.values.toList()
      ..sort((a, b) => b.sortOrder.compareTo(a.sortOrder));
    return {
      'format': backupFormat,
      'version': backupVersion + 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'anime': anime.map((entry) => entry.toJson()).toList(),
      'diaries': diaries.map((diary) => diary.toJson()).toList(),
      'plans': plans.map((plan) => plan.toJson()).toList(),
    };
  }

  String exportJson({bool pretty = true}) {
    final map = exportMap();
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(map)
        : jsonEncode(map);
  }

  /// 把远端 / 备份数据按 `updatedAt` 合并进本地（后修改胜出）。
  ///
  /// 返回 (新增/更新条数, 被跳过的条数)。
  Future<MergeResult> mergeJson(
    Map<String, dynamic> data, {
    bool persist = true,
  }) async {
    var changed = 0;
    var skipped = 0;

    final animeRaw = data['anime'];
    if (animeRaw is List) {
      for (final item in animeRaw) {
        if (item is! Map) continue;
        final incoming = AnimeEntry.fromJson(Map<String, dynamic>.from(item));
        if (incoming.key.isEmpty) continue;
        final local = _anime[incoming.key];
        if (local == null || incoming.updatedAt >= local.updatedAt) {
          if (local != null &&
              incoming.updatedAt == local.updatedAt &&
              local.toJson().toString() == incoming.toJson().toString()) {
            skipped++;
            continue;
          }
          _anime[incoming.key] = incoming;
          if (persist) await _animeBox?.put(incoming.key, incoming);
          changed++;
        } else {
          skipped++;
        }
      }
      _coverIndexDirty = true;
    }

    final diaryRaw = data['diaries'];
    if (diaryRaw is List) {
      for (final item in diaryRaw) {
        if (item is! Map) continue;
        final incoming = DiaryEntry.fromJson(Map<String, dynamic>.from(item));
        if (incoming.id.isEmpty) continue;
        final local = _diaries[incoming.id];
        if (local != null && incoming.updatedAt == local.updatedAt) {
          // 时间戳一样就比较内容：导入自己的备份不该被算成「变更」。
          if (local.toJson().toString() == incoming.toJson().toString()) {
            skipped++;
            continue;
          }
        }
        if (local == null || incoming.updatedAt >= local.updatedAt) {
          _diaries[incoming.id] = incoming;
          if (persist) await _diaryBox?.put(incoming.id, incoming);
          changed++;
        } else {
          skipped++;
        }
      }
    }

    final planRaw = data['plans'];
    if (planRaw is List) {
      for (final item in planRaw) {
        if (item is! Map) continue;
        final incoming = AnimePlan.fromJson(Map<String, dynamic>.from(item));
        if (incoming.id.isEmpty) continue;
        final local = _plans[incoming.id];
        if (local != null && incoming.updatedAt == local.updatedAt) {
          if (local.toJson().toString() == incoming.toJson().toString()) {
            skipped++;
            continue;
          }
        }
        if (local == null || incoming.updatedAt >= local.updatedAt) {
          _plans[incoming.id] = incoming;
          if (persist) await _planBox?.put(incoming.id, incoming);
          changed++;
        } else {
          skipped++;
        }
      }
    }

    if (changed > 0) notifyListeners();
    return MergeResult(changed: changed, skipped: skipped);
  }

  /// 用一份备份数据**整份替换**本地库（先清空再灌），返回写入条数。
  ///
  /// 与 [mergeJson] 的唯一差别：本地多出来的条目会被删掉。
  ///
  /// 这是 WebDAV 同步「以云端为准」那一条分支的落地方式，也是「删除能同步」
  /// 的全部原理 —— 传的是「现在完整长什么样」，而不是「我又加了什么」。
  ///
  /// 两条前提：
  /// - 调用方必须先把图片准备好（缺图下载 + `BackupImages.rewritePaths`），
  ///   否则灌进来的会是另一台设备的绝对路径，图全断链；
  /// - 先解析成功、再清空（这里就是这么做的）：解析失败直接抛，
  ///   本地库一个字都不动，避免「清了一半发现格式错」。
  Future<int> replaceAll(Map<String, dynamic> data) async {
    final anime = <String, AnimeEntry>{};
    final animeRaw = data['anime'];
    if (animeRaw is List) {
      for (final item in animeRaw) {
        if (item is! Map) continue;
        final entry = AnimeEntry.fromJson(Map<String, dynamic>.from(item));
        if (entry.key.isEmpty) continue;
        anime[entry.key] = entry;
      }
    }

    final diaries = <String, DiaryEntry>{};
    final diaryRaw = data['diaries'];
    if (diaryRaw is List) {
      for (final item in diaryRaw) {
        if (item is! Map) continue;
        final diary = DiaryEntry.fromJson(Map<String, dynamic>.from(item));
        if (diary.id.isEmpty) continue;
        diaries[diary.id] = diary;
      }
    }

    final plans = <String, AnimePlan>{};
    final planRaw = data['plans'];
    if (planRaw is List) {
      for (final item in planRaw) {
        if (item is! Map) continue;
        final plan = AnimePlan.fromJson(Map<String, dynamic>.from(item));
        if (plan.id.isEmpty) continue;
        plans[plan.id] = plan;
      }
    }

    try {
      await _animeBox?.clear();
      if (anime.isNotEmpty) await _animeBox?.putAll(anime);
      await _diaryBox?.clear();
      if (diaries.isNotEmpty) await _diaryBox?.putAll(diaries);
      await _planBox?.clear();
      if (plans.isNotEmpty) await _planBox?.putAll(plans);
    } catch (e) {
      // 写盘失败必须让调用方知道：先 clear 再 putAll 不是原子的，中途失败会
      // 留下「内存是新数据、磁盘是半截」的状态。原来这里只记日志照旧返回
      // 成功条数，同步流程接着 commit 指纹 —— 下次同步就会报「已是最新」，
      // 云端数据被挡在外面，本机却一直是空的。
      KazumiLogger().e('Library: 整份替换写盘失败', error: e);
      throw const LibraryWriteException(
        '本地数据写入失败，这次同步已中止（云端未改动）',
      );
    }

    _anime
      ..clear()
      ..addAll(anime);
    _diaries
      ..clear()
      ..addAll(diaries);
    _plans
      ..clear()
      ..addAll(plans);
    _coverIndexDirty = true;
    notifyListeners();
    KazumiLogger().i(
      'Library: 已整份替换为 ${anime.length} 部番剧 / '
      '${diaries.length} 篇日记 / ${plans.length} 个计划',
    );
    return anime.length + diaries.length + plans.length;
  }

  /// 解析 JSON 文本并合并，格式不对时抛 [FormatException]。
  Future<MergeResult> importJsonText(String text) async {
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const FormatException('不是有效的看番日记备份文件');
    }
    final map = Map<String, dynamic>.from(decoded);
    final format = map['format'];
    if (format != null && format != backupFormat) {
      throw FormatException('文件格式不是 $backupFormat');
    }
    if (map['anime'] is! List && map['diaries'] is! List) {
      throw const FormatException('文件里没有 anime / diaries 字段');
    }
    return mergeJson(map);
  }
}

class MergeResult {
  const MergeResult({required this.changed, required this.skipped});

  final int changed;
  final int skipped;

  bool get isEmpty => changed == 0;
}

/// 整份替换写盘失败。
///
/// 独立的类型（而不是随便一个 Exception）是为了让同步层能原样把
/// [message] 交给结果弹窗：这句是给人看的，不需要再包一层技术细节。
class LibraryWriteException implements Exception {
  const LibraryWriteException(this.message);

  final String message;

  @override
  String toString() => message;
}
