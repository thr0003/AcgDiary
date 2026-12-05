import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/tonal_card.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/modules/entry/review_bubble.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/diary/diary_editor_page.dart';
import 'package:acg_diary/pages/diary/diary_images.dart';
import 'package:acg_diary/pages/settings/sync_conflict_dialog.dart';
import 'package:acg_diary/pages/settings/sync_result_dialog.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';
import 'package:acg_diary/utils/kf_date.dart';
import 'package:acg_diary/utils/page_memory.dart';
import 'package:acg_diary/utils/theme.dart';

class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key});

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> {
  /// 「想看很久」的门槛：加入想看超过这么多天才进回忆。
  static const int _wantToWatchMemoryDays = 180;

  /// 一轮回忆拿几条。全摆出来太多，看完也记不住。
  static const int _memoryPerSession = 5;

  /// 每条回忆停留多久，到点自动换下一条。
  static const Duration _memoryInterval = Duration(seconds: 7);

  final ScrollController _scroll = ScrollController();

  /// 滚动位置在 [PageMemory] 里的键（进程内记忆，退出即清）。
  static const String _scrollMemoryKey = 'diary.offset';
  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _monthKeys = {};
  final Map<String, GlobalKey> _cardKeys = {};

  /// 初始月份取最新一篇日记所在月，没有日记才退回今天。
  /// 会话 AX：原来写死 DateTime.now()，最新日记在旧月份时一打开就与列表错位。
  late final ValueNotifier<DateTime> _visibleMonth = ValueNotifier(
    _initialVisibleMonth(),
  );

  DateTime _initialVisibleMonth() {
    final diaries = LibraryStore.instance.allDiaries;
    if (diaries.isEmpty) {
      final now = DateTime.now();
      return DateTime(now.year, now.month);
    }
    var latest = diaries.first.dateTime;
    for (final diary in diaries) {
      final date = diary.dateTime;
      if (date.isAfter(latest)) latest = date;
    }
    return DateTime(latest.year, latest.month);
  }

  String _focusDate = '';
  String _keyword = '';
  bool _searching = false;

  /// 同步进行中：按钮换成转圈并禁用，防重复点（和「数据库」页一致）。
  bool _syncing = false;

  bool _programmaticScroll = false;
  bool _newestFirst = GStorage.getSetting(AppSettings.diarySortNewest);
  int _memoryIndex = 0;

  /// 本轮抽出来的回忆（最多 [_memoryPerSession] 条，顺序随机）。
  List<_MemoryItem> _memories = const [];

  /// 候选集合的指纹：内容没变就不重新洗牌，免得刚看完就被打乱。
  String _memorySignature = '';
  Timer? _memoryTimer;
  final Random _random = Random();

  List<_MonthSection> _sections = const [];

  /// 同一日期可能有多篇日记，跳转时取第一篇。
  final Map<String, String> _dateToDiaryId = {};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncMonthFromScroll);
    _scroll.addListener(_rememberScrollPosition);
    LibraryStore.instance.addListener(_onLibraryChanged);
    _refreshMemories();
    _restoreScrollPosition();
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onLibraryChanged);
    _memoryTimer?.cancel();
    _scroll.dispose();
    _visibleMonth.dispose();
    super.dispose();
  }

  void _onLibraryChanged() {
    if (!mounted) return;
    _refreshMemories();
    setState(() {});
  }

  void _rebuildSections() {
    final diaries = LibraryStore.instance.queryDiaries(
      byDate: true,
      keyword: _keyword,
    );
    if (!_newestFirst) {
      diaries.sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        if (byDate != 0) return byDate;
        return a.createdAt.compareTo(b.createdAt);
      });
    }
    final grouped = <String, List<DiaryEntry>>{};
    final months = <String, DateTime>{};
    for (final diary in diaries) {
      final key = diary.yearMonth;
      grouped.putIfAbsent(key, () => []).add(diary);
      months[key] = DateTime(diary.dateTime.year, diary.dateTime.month);
    }
    // grouped 的插入顺序已经跟着排序走了，月份标题顺序不用再单独排。
    final keys = grouped.keys.toList();
    _sections = [
      for (final key in keys)
        _MonthSection(key: key, month: months[key]!, entries: grouped[key]!),
    ];
    _monthKeys.removeWhere((key, _) => !grouped.containsKey(key));
    for (final key in keys) {
      _monthKeys.putIfAbsent(key, () => GlobalKey());
    }
    _dateToDiaryId.clear();
    for (final section in _sections) {
      for (final entry in section.entries) {
        _dateToDiaryId.putIfAbsent(entry.date, () => entry.id);
      }
    }
  }

  List<Object> get _listItems {
    final items = <Object>[];
    for (final section in _sections) {
      items.add(section);
      items.addAll(section.entries);
    }
    return items;
  }

  // ------------------------------------------------------------ 滚动联动

  /// 日记列表滚到哪个月，日历就自动切到哪个月。
  /// 参照线是滚动区视口的顶部，找最后一个已经滚到顶上的月份。
  /// 从内存里取回上次的滚动位置。
  ///
  /// 切 tab 时 Modular 的 `RouterOutlet` 会把整个页面 State 拆掉重建
  /// （见 [PageMemory] 的注释），所以位置只能自己记。等列表真正布局出
  /// 可滚动范围再跳，否则 `maxScrollExtent` 还是 0，一跳就白跳。
  void _restoreScrollPosition() {
    final saved = PageMemory.readOffset(_scrollMemoryKey);
    if (saved == null) return;
    var attempts = 0;

    void restore() {
      if (!mounted) return;
      if (!_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) {
        if (attempts++ < 3) {
          WidgetsBinding.instance.addPostFrameCallback((_) => restore());
        }
        return;
      }
      _scroll.jumpTo(saved.clamp(0.0, _scroll.position.maxScrollExtent));
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => restore());
  }

  /// 随时把位置记进内存。
  ///
  /// **不能等 dispose 再记**：页面销毁时 ScrollController 已经 detach，
  /// `hasClients` 为 false，取不到 offset。搜索态下的偏移不算「原来的位置」，
  /// 那时候不覆盖旧记录。
  void _rememberScrollPosition() {
    if (_keyword.isNotEmpty || !_scroll.hasClients) return;
    PageMemory.writeOffset(_scrollMemoryKey, _scroll.offset);
  }

  void _syncMonthFromScroll() {
    if (_programmaticScroll || _sections.isEmpty || !_scroll.hasClients) {
      return;
    }
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    final top = viewport.localToGlobal(Offset.zero).dy;

    // 会话 AX：懒加载列表会把滚出视口的月份标题回收（currentContext 为 null）。
    // 旧逻辑在这里 continue，全部跳过就兜底成 _sections.first（最新月），
    // 于是滚到 2 月时日历被锁死在 11 月。改为标题不在时用该月仍构建着的
    // 日记卡片取位置（标题就在第一张卡片上方，用它近似）。
    double? sectionDy(_MonthSection section) {
      final headerCtx = _monthKeys[section.key]?.currentContext;
      if (headerCtx != null) {
        final box = headerCtx.findRenderObject() as RenderBox?;
        if (box != null) return box.localToGlobal(Offset.zero).dy;
      }
      for (final entry in section.entries) {
        final cardCtx = _cardKeys[entry.id]?.currentContext;
        if (cardCtx == null) continue;
        final box = cardCtx.findRenderObject() as RenderBox?;
        if (box != null) return box.localToGlobal(Offset.zero).dy;
      }
      return null;
    }

    String? current;
    for (final section in _sections) {
      final dy = sectionDy(section);
      // 该月标题和卡片都被回收：要么远在视口上方、要么还没构建。
      // 跳过，绝不猜月份。
      if (dy == null) continue;
      if (dy <= top + 16) {
        current = section.key;
      } else {
        break;
      }
    }
    // 一个可定位元素都没有：保持日历原样，不要再跳回最新月。
    if (current == null) return;

    final parsed = current.split('-');
    if (parsed.length != 2) return;
    final month = DateTime(int.parse(parsed[0]), int.parse(parsed[1]));
    if (month.year != _visibleMonth.value.year ||
        month.month != _visibleMonth.value.month) {
      _visibleMonth.value = month;
    }
  }

  Future<void> _jumpToMonth(DateTime month) async {
    _visibleMonth.value = DateTime(month.year, month.month);
    final section = _sections
        .where(
          (item) =>
              item.month.year == month.year && item.month.month == month.month,
        )
        .toList();
    if (section.isEmpty) return;
    final target = section.first;
    _programmaticScroll = true;
    final ctx = _monthKeys[target.key]?.currentContext;
    try {
      if (ctx != null) {
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: 0,
        );
      } else {
        final index = _listItems.indexWhere(
          (item) => item is _MonthSection && item.key == target.key,
        );
        if (index >= 0 && _scroll.hasClients) {
          final max = _scroll.position.maxScrollExtent;
          final ratio = _listItems.isEmpty ? 0.0 : index / _listItems.length;
          await _scroll.animateTo(
            (max * ratio).clamp(0.0, max),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          );
        }
      }
    } finally {
      _programmaticScroll = false;
    }
  }

  Future<void> _jumpToDate(String date, {bool focus = true}) async {
    final parsed = DateTime.tryParse(date);
    if (parsed == null) return;
    await _jumpToMonth(DateTime(parsed.year, parsed.month));
    if (focus) {
      setState(() => _focusDate = date);
    }
    await Future<void>.delayed(const Duration(milliseconds: 280));
    final id = _dateToDiaryId[date];
    final ctx = id == null ? null : _cardKeys[id]?.currentContext;
    if (ctx != null) {
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        alignment: 0.1,
      );
    }
  }

  // ------------------------------------------------------------------ 操作

  /// 右上角「同步」：和「数据库」页同一个入口、同一套结果弹窗。
  ///
  /// 日记页以前只能绕去设置里同步，用户 2026-12-05 要求在这里也放一个。
  /// 同步会整体替换本地数据，`LibraryStore` 的通知会自己把列表刷一遍。
  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final report = await KanfanSync.instance.syncNow(
        onConflict: SyncConflictDialog.ask,
      );
      if (!mounted) return;
      await SyncResultDialog.show(context, report);
      // 整份替换后旧对象已作废：等结果框关掉再回首页，免得把框一起 pop 掉。
      if (report.replaced) KanfanSync.instance.returnHome();
    } catch (error) {
      KazumiLogger().w('DiaryPage: sync failed', error: error);
      if (mounted) {
        await SyncResultDialog.showError(context, error, title: '同步没有成功');
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openEditor({DiaryEntry? diary, String? date}) async {
    await context.pushNamed(
      '/diaryEditor/',
      arguments: DiaryEditorArgs(diary: diary, date: date),
    );
    if (!mounted) return;
    setState(() {});
  }

  /// 点卡片先进查看页（只读），要改再在查看页点「编辑」。
  Future<void> _openDetail(DiaryEntry diary) async {
    await context.pushNamed('/diaryDetail/${diary.id}');
    if (!mounted) return;
    setState(() {});
  }

  int get _earliestYear {
    var year = _visibleMonth.value.year;
    for (final diary in LibraryStore.instance.allDiaries) {
      if (diary.dateTime.year < year) year = diary.dateTime.year;
    }
    return year;
  }

  Future<void> _openFilterPanel() async {
    final month = _visibleMonth.value;
    await showDialog<void>(
      context: context,
      builder: (_) => _DiaryFilterPanel(
        year: month.year,
        month: month.month,
        newestFirst: _newestFirst,
        minYear: _earliestYear,
        maxYear: DateTime.now().year,
        onJump: (year, targetMonth) =>
            _jumpToMonth(DateTime(year, targetMonth)),
        onClose: () => Navigator.of(context).maybePop(),
        onSortChanged: (value) async {
          setState(() => _newestFirst = value);
          await GStorage.putSetting(AppSettings.diarySortNewest, value);
        },
      ),
    );
  }

  // ------------------------------------------------------------ 回忆卡数据

  List<_MemoryItem> _memoryItems() {
    final today = DateTime.now();
    final items = <_MemoryItem>[];
    final store = LibraryStore.instance;

    // ① 周年日记：同月同日的旧日记。
    for (final diary in store.allDiaries) {
      final date = diary.dateTime;
      if (date.month != today.month || date.day != today.day) continue;
      final years = today.year - date.year;
      if (years <= 0) continue;
      final linked = diary.linkedAnimeKeys
          .map(store.animeByKey)
          .whereType<AnimeEntry>()
          .toList();
      items.add(
        _MemoryItem(
          tag: '$years 年前的今天',
          title: diary.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 ${date.day} 日 · 日记',
          quote: diary.excerpt,
          coverUrl: linked.isEmpty ? '' : linked.first.coverSource,
          diaryDate: diary.date,
        ),
      );
    }

    // ② 想看很久：状态仍在「想看」、加入超过门槛天数。
    for (final entry in store.allAnime) {
      if (entry.status != AnimeStatus.wantToWatch) continue;
      if (entry.createdAt <= 0) continue;
      final added = DateTime.fromMillisecondsSinceEpoch(entry.createdAt);
      final days = today.difference(added).inDays;
      if (days < _wantToWatchMemoryDays) continue;
      items.add(
        _MemoryItem(
          tag: '等了 $days 天',
          title: entry.displayTitle,
          meta: '${added.year}.${added.month}.${added.day} 加入 · 想看',
          quote: '',
          coverUrl: entry.coverSource,
          entryKey: entry.key,
        ),
      );
    }

    // ③ 旧简评：随机一条往年简评（按当天日期取模，同一天结果稳定）。
    final bubbles = <(AnimeEntry, ReviewBubble)>[];
    for (final entry in store.allAnime) {
      for (final bubble in entry.sortedReviews) {
        final date = DateTime.tryParse(bubble.date);
        if (date == null || date.year >= today.year) continue;
        bubbles.add((entry, bubble));
      }
    }
    if (bubbles.isNotEmpty) {
      final dayOfYear = today.difference(DateTime(today.year)).inDays;
      final picked = bubbles[dayOfYear % bubbles.length];
      final entry = picked.$1;
      final bubble = picked.$2;
      final years =
          today.year - (DateTime.tryParse(bubble.date)?.year ?? today.year);
      items.add(
        _MemoryItem(
          tag: '$years 年前的简评',
          title: entry.displayTitle,
          meta: '${bubble.date} · 简评',
          quote: bubble.text,
          coverUrl: entry.coverSource,
          entryKey: entry.key,
        ),
      );
    }

    // ④ 看完周年：finishDate 同月同日，且看完不是「记不清了」的模糊日期。
    for (final entry in store.allAnime) {
      if (entry.hasFinishApprox) continue;
      final date = DateTime.tryParse(entry.finishDate);
      if (date == null) continue;
      if (date.month != today.month || date.day != today.day) continue;
      final years = today.year - date.year;
      if (years <= 0) continue;
      items.add(
        _MemoryItem(
          tag: '$years 年前看完',
          title: entry.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 ${date.day} 日 · 看过',
          quote: entry.sortedReviews.isEmpty
              ? ''
              : entry.sortedReviews.first.text,
          coverUrl: entry.coverSource,
          entryKey: entry.key,
        ),
      );
    }

    return items;
  }

  void _openMemory(_MemoryItem item) {
    if (item.diaryDate != null) {
      _jumpToDate(item.diaryDate!);
      return;
    }
    final key = item.entryKey;
    if (key == null || key.isEmpty) return;
    context.pushNamed('/animeDetail/', arguments: AnimeDetailArgs(key: key));
  }

  /// 抽本轮要展示的 5 条回忆。
  ///
  /// 候选内容没变就沿用上一轮（包括当前看到第几条），只有日记 / 档案真的
  /// 变了才重新洗牌——否则每次 setState 都会换一套，看着像在乱跳。
  void _refreshMemories() {
    final all = _memoryItems();
    final signature = all
        .map((item) => '${item.tag}\u0001${item.title}\u0001${item.meta}')
        .join('\u0002');
    if (signature == _memorySignature && _memories.isNotEmpty) return;
    _memorySignature = signature;
    final pool = List<_MemoryItem>.of(all)..shuffle(_random);
    _memories = pool.take(_memoryPerSession).toList();
    if (_memoryIndex >= _memories.length) _memoryIndex = 0;
    _restartMemoryTimer();
  }

  /// 每条 7 秒自动往后走，走完一圈回到第一条。
  void _restartMemoryTimer() {
    _memoryTimer?.cancel();
    _memoryTimer = null;
    if (_memories.length < 2) return;
    _memoryTimer = Timer.periodic(_memoryInterval, (_) {
      if (!mounted) return;
      setState(() => _memoryIndex = (_memoryIndex + 1) % _memories.length);
    });
  }

  /// 点小圆点直接跳过去，并把 7 秒重新计时。
  void _selectMemory(int index) {
    if (index != _memoryIndex) setState(() => _memoryIndex = index);
    _restartMemoryTimer();
  }

  /// 鼠标按住左右滑翻页：delta < 0 上一条、> 0 下一条，走完一圈回到另一头。
  void _swipeMemory(int delta) {
    if (_memories.isEmpty) return;
    final len = _memories.length;
    _selectMemory((_memoryIndex + delta + len) % len);
  }

  @override
  Widget build(BuildContext context) {
    _rebuildSections();
    final items = _listItems;
    final memories = _memories;
    final memoryIndex = memories.isEmpty
        ? 0
        : _memoryIndex.clamp(0, memories.length - 1);

    final theme = Theme.of(context);
    return Scaffold(
      appBar: SysAppBar(
        // 和数据库 / 计划表 / 小组件等其他 tab 对齐：72 高的工具栏 +
        // headlineSmall 加粗标题（2026-12-05 用户指出电脑版日记的顶栏
        // 比其他页矮一截，原来是没传 toolbarHeight，走了默认的 56）。
        needTopOffset: false,
        toolbarHeight: 72,
        title: _searching
            ? TextField(
                autofocus: true,
                // 工具栏 72 了，输入框字号也跟着抬一档，不然显得很小。
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                decoration: const InputDecoration(
                  hintText: '搜索日记',
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _keyword = value),
              )
            : Text(
                '日记',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
        actions: [
          IconButton(
            tooltip: _searching ? '关闭搜索' : '搜索日记',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _keyword = '';
            }),
          ),
          // 同步按钮和「数据库」页同位置（最右）。原来跟数据库页一样带「同步」两个字，
          // 但搜索激活后标题位是输入框，窄窗口下被两个 action 挤得太窄，
          // 2026-12-05 用户要求收成纯图标。
          IconButton(
            tooltip: '同步',
            onPressed: _syncing ? null : _sync,
            icon: _syncing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '新建日记',
        shape: const CircleBorder(),
        onPressed: () => _openEditor(),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TonalCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: ValueListenableBuilder<DateTime>(
                valueListenable: _visibleMonth,
                builder: (context, month, _) {
                  final calendar = _FullMonthCalendar(
                    month: month,
                    diaryDates: LibraryStore.instance.diaryDates,
                    selectedDate: _focusDate,
                    onOpenFilter: _openFilterPanel,
                    onDateSelected: (date) => _jumpToDate(date),
                  );
                  final memoryCard = _MemorySwipe(
                    enabled: memories.length > 1,
                    onSwipe: _swipeMemory,
                    child: _MemoryCard(
                      items: memories,
                      index: memoryIndex,
                      onSelect: _selectMemory,
                      onTap: memories.isEmpty
                          ? null
                          : () => _openMemory(memories[memoryIndex]),
                    ),
                  );
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth < 520) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            calendar,
                            const SizedBox(height: 12),
                            // 竖排时没有日历给高度，给个固定高度让封面有得撑。
                            SizedBox(height: 210, child: memoryCard),
                          ],
                        );
                      }
                      // 日历高度由自身内容决定（固定按 6 行排版，不随月份变），
                      // 回忆卡用 Positioned.fill 铺满同一高度。
                      //
                      // 这里不能用 IntrinsicHeight：量 intrinsic 会向下问到回忆卡里的
                      // 封面组件 EntryCover，而它内部是 LayoutBuilder，Flutter 明确
                      // 不允许 LayoutBuilder 回答 intrinsic 查询 —— debug 下直接断言失败
                      // （满屏 RenderBox was not laid out），release 剥掉断言才看不出来。
                      return Stack(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(width: 296, child: calendar),
                              const SizedBox(width: 18),
                            ],
                          ),
                          Positioned.fill(left: 296 + 18, child: memoryCard),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
          Expanded(
            child: KeyedSubtree(
              key: _viewportKey,
              child: items.isEmpty
                  ? _emptyState(context)
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        if (item is _MonthSection) {
                          return _MonthHeader(
                            key: _monthKeys[item.key],
                            title: monthTitle(item.month),
                          );
                        }
                        final diary = item as DiaryEntry;
                        return _DiaryCard(
                          key: _cardKeys.putIfAbsent(
                            diary.id,
                            () => GlobalKey(),
                          ),
                          diary: diary,
                          animeTitle: _animeTitle(diary),
                          // 卡片不画焦点边框：进二级页面再返回会残留一圈 primary
                          // 描边，看起来像选中框（focus 只用于日历选中）。
                          onTap: () => _openDetail(diary),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String _animeTitle(DiaryEntry diary) {
    final titles = [
      for (final key in diary.linkedAnimeKeys)
        if (LibraryStore.instance.animeByKey(key) case final entry?)
          entry.displayTitle,
    ];
    if (titles.isEmpty) return '';
    if (titles.length <= 2) return titles.join('、');
    return '${titles.take(2).join('、')} 等 ${titles.length} 部';
  }

  Widget _emptyState(BuildContext context) {
    final searching = _keyword.trim().isNotEmpty;
    return GeneralEmptyState(
      icon: searching ? Icons.search_off : Icons.menu_book_outlined,
      title: searching ? '没有匹配的日记' : '还没有日记',
      actions: [
        if (!searching)
          FilledButton.tonalIcon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.edit_outlined),
            label: const Text('写第一篇'),
          ),
      ],
    );
  }
}

class _MonthSection {
  _MonthSection({
    required this.key,
    required this.month,
    required this.entries,
  });

  final String key;
  final DateTime month;
  final List<DiaryEntry> entries;
}

/// 回忆卡的拖拽外壳：鼠标按住左右滑超过阈值就翻页，带跟手位移与回弹。
///
/// 横向拖拽与卡片/圆点的点击由手势竞技场自动区分：拖动时 drag 胜出不会误触
/// 打开详情，轻点时 tap 胜出照常跳转。
class _MemorySwipe extends StatefulWidget {
  const _MemorySwipe({
    required this.enabled,
    required this.onSwipe,
    required this.child,
  });

  final bool enabled;
  final ValueChanged<int> onSwipe;
  final Widget child;

  @override
  State<_MemorySwipe> createState() => _MemorySwipeState();
}

class _MemorySwipeState extends State<_MemorySwipe> {
  static const double _threshold = 48;
  double _dx = 0;

  void _onUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    setState(() => _dx += details.delta.dx);
  }

  void _onEnd(DragEndDetails details) {
    if (!widget.enabled || _dx == 0) return;
    final dx = _dx;
    setState(() => _dx = 0);
    if (dx.abs() >= _threshold) {
      widget.onSwipe(dx < 0 ? 1 : -1);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      onHorizontalDragCancel: () => setState(() => _dx = 0),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(_dx, 0, 0),
        child: widget.child,
      ),
    );
  }
}

class _MemoryItem {
  const _MemoryItem({
    required this.tag,
    required this.title,
    required this.meta,
    required this.quote,
    this.coverUrl = '',
    this.diaryDate,
    this.entryKey,
  });

  final String tag;
  final String title;
  final String meta;
  final String quote;
  final String coverUrl;
  final String? diaryDate;
  final String? entryKey;
}

/// 放大的回忆卡：一次一条，7 秒自动翻，底部一排小圆点。
class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    required this.items,
    required this.index,
    required this.onSelect,
    required this.onTap,
  });

  final List<_MemoryItem> items;
  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    // 强调色全部取主题：primary 会随明/暗主题自动深浅，标题用 onSurface。
    final accent = colors.primary;
    final titleColor = colors.onSurface;
    // 遮罩主体用中性黑/白保证文字可读，再淡染一点主题色。
    final scrim = Color.alphaBlend(
      accent.withValues(alpha: dark ? 0.12 : 0.08),
      (dark ? Colors.black : Colors.white).withValues(alpha: 0.72),
    );

    if (items.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            accent.withValues(alpha: dark ? 0.10 : 0.08),
            colors.surfaceContainerLow,
          ),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.3)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.auto_awesome_outlined, size: 26, color: accent),
            const SizedBox(height: 10),
            Text(
              '多写几篇日记就会出现回忆',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: accent),
            ),
          ],
        ),
      );
    }

    final item = items[index];
    final hasCover = item.coverUrl.trim().isNotEmpty;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            // 底层：当前条目的封面放大模糊做背景，没有封面时退回原来纯色底。
            if (hasCover)
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                  child: Transform.scale(
                    scale: 1.2,
                    child: Opacity(
                      opacity: dark ? 0.55 : 0.32,
                      child: EntryCover(url: item.coverUrl),
                    ),
                  ),
                ),
              ),
            // 遮罩：压暗背景，保证右列文字可读（中性底 + 主题色淡染）。
            Positioned.fill(child: Container(color: scrim)),
            // 前景：左列只放封面，右列从上到下依次是标签/标题/时间/引言/圆点。
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                // 外层 Positioned.fill 已给出有界高度，stretch 在这里安全，
                // 右列撑满整卡、圆点用 Spacer 沉到底部。
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 封面跟着卡片内高走（3:4），上 / 下 / 左都贴内边距，不再留空。
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: AspectRatio(
                      aspectRatio: 3 / 4,
                      child: hasCover
                          ? EntryCover(url: item.coverUrl)
                          : ColoredBox(
                              color: colors.surfaceContainerHighest,
                              child: Icon(
                                Icons.movie_outlined,
                                size: 24,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.secondaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            item.tag,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.onSecondaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(height: 9),
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: titleColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          item.meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (item.quote.trim().isNotEmpty) ...[
                          Text(
                            '那年你写下：',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: accent,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.quote,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: titleColor,
                              height: 1.5,
                            ),
                          ),
                        ],
                        const Spacer(),
                        // 页码换成小圆点：一排点就能看出总共几条、看到第几条。
                        // 外层 Positioned.fill 已给出有界高度，Spacer 安全。
                        SizedBox(
                          height: 18,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var i = 0; i < items.length; i++)
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => onSelect(i),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 180,
                                        ),
                                        curve: Curves.easeOut,
                                        width: i == index ? 7 : 5,
                                        height: i == index ? 7 : 5,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: i == index
                                              ? accent
                                              : accent.withValues(alpha: 0.28),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 完整整月日历（不折叠），点上方年月弹筛选面板。
class _FullMonthCalendar extends StatelessWidget {
  const _FullMonthCalendar({
    required this.month,
    required this.diaryDates,
    required this.selectedDate,
    required this.onOpenFilter,
    required this.onDateSelected,
  });

  final DateTime month;
  final Set<String> diaryDates;
  final String selectedDate;
  final VoidCallback onOpenFilter;
  final ValueChanged<String> onDateSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final firstDay = DateTime(month.year, month.month, 1);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    // 周一起始：weekday 1(周一) -> 0
    final leading = firstDay.weekday - 1;
    final rows = ((leading + daysInMonth + 6) ~/ 7);
    final today = formatYmd(DateTime.now());
    // 一个月可能是 4 / 5 / 6 行。上方整张卡片（日历 + 回忆卡）不应该跟着
    // 月份跳高跳低，所以一律按 6 行的总高排版：行高不变，行数少的月份
    // 下方留空。日历自身高度恒定，外层 Stack 的高度（即这张卡片的高度）也恒定。
    const rowHeight = 34.0;
    const gridHeight = rowHeight * 6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 年月标题居中放在日历正上方（会话 CV：原来靠左，跟整块日历的
        // 视觉重心不一致），字号从 titleSmall 提到 titleMedium。
        Align(
          alignment: Alignment.center,
          child: InkWell(
            onTap: onOpenFilter,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    monthTitle(month),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_drop_down,
                    size: 22,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final label in weekdayShort)
              Expanded(
                child: Center(
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        // 固定 6 行的高度，实际行数不足时下方留空（行距不动）。
        SizedBox(
          height: gridHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var row = 0; row < rows; row++)
                Row(
                  children: [
                    for (var col = 0; col < 7; col++)
                      Expanded(
                        child: _dayCell(
                          context,
                          row * 7 + col - leading + 1,
                          daysInMonth,
                          today,
                          rowHeight,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _dayCell(
    BuildContext context,
    int day,
    int daysInMonth,
    String today,
    double rowHeight,
  ) {
    if (day < 1 || day > daysInMonth) {
      return SizedBox(height: rowHeight);
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = DateTime(month.year, month.month, day);
    final ymd = formatYmd(date);
    final hasDiary = diaryDates.contains(ymd);
    final isToday = today == ymd;
    final selected = selectedDate == ymd;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onDateSelected(ymd),
      child: SizedBox(
        height: rowHeight,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 点击反馈与日格同形：只铺在 24×24 的圆角格上，不再铺满整个格子。
            Material(
              color: hasDiary ? colors.secondaryContainer : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
                side: isToday
                    ? BorderSide(color: colors.primary, width: 1.2)
                    : selected
                    ? BorderSide(color: colors.outline, width: 1)
                    : BorderSide.none,
              ),
              child: InkWell(
                customBorder: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                ),
                onTap: () => onDateSelected(ymd),
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: Center(
                    child: Text(
                      '$day',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: hasDiary
                            ? colors.onSecondaryContainer
                            : isToday || selected
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                        fontWeight: hasDiary || isToday || selected
                            ? FontWeight.w600
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 1),
            Container(
              width: 3,
              height: 3,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hasDiary ? colors.primary : Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 点年月弹出的筛选面板：年份左右切 + 1–12 月网格 + 排序。
class _DiaryFilterPanel extends StatefulWidget {
  const _DiaryFilterPanel({
    required this.year,
    required this.month,
    required this.newestFirst,
    required this.minYear,
    required this.maxYear,
    required this.onJump,
    required this.onClose,
    required this.onSortChanged,
  });

  final int year;
  final int month;
  final bool newestFirst;
  final int minYear;
  final int maxYear;
  final void Function(int year, int month) onJump;
  final VoidCallback onClose;
  final ValueChanged<bool> onSortChanged;

  @override
  State<_DiaryFilterPanel> createState() => _DiaryFilterPanelState();
}

class _DiaryFilterPanelState extends State<_DiaryFilterPanel> {
  late int _year = widget.year;
  late int _month = widget.month;
  late bool _newestFirst = widget.newestFirst;

  void _stepYear(int delta) {
    final year = _year + delta;
    if (year < widget.minYear || year > widget.maxYear) return;
    setState(() => _year = year);
    widget.onJump(year, _month);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 320,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '年份',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              Row(
                children: [
                  IconButton(
                    tooltip: '上一年',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _stepYear(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      '$_year 年',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '下一年',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _stepYear(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const Divider(height: 16),
              Text(
                '月份',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var value = 1; value <= 12; value++)
                    SizedBox(
                      width: 64,
                      child: InkWell(
                        onTap: () {
                          setState(() => _month = value);
                          widget.onJump(_year, value);
                          widget.onClose();
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _month == value
                                ? colors.secondaryContainer
                                : colors.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '$value 月',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: _month == value
                                  ? colors.onSecondaryContainer
                                  : colors.onSurfaceVariant,
                              fontWeight: _month == value
                                  ? FontWeight.w600
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const Divider(height: 20),
              Text(
                '排序',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _SortChip(
                    label: '最新优先',
                    selected: _newestFirst,
                    onTap: () {
                      setState(() => _newestFirst = true);
                      widget.onSortChanged(true);
                    },
                  ),
                  const SizedBox(width: 8),
                  _SortChip(
                    label: '最早优先',
                    selected: !_newestFirst,
                    onTap: () {
                      setState(() => _newestFirst = false);
                      widget.onSortChanged(false);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? colors.secondaryContainer
              : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: selected
                ? colors.onSecondaryContainer
                : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      // 卡片本身就在列表的 16 内边距里，标签左沿不额外缩进，跟卡片对齐。
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            // 主题色淡底：primary 兑透明度，深浅主题都只是淡淡一层。
            color: colors.primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.primary,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _DiaryCard extends StatefulWidget {
  const _DiaryCard({
    super.key,
    required this.diary,
    required this.animeTitle,
    required this.onTap,
  });

  final DiaryEntry diary;
  final String animeTitle;
  final VoidCallback onTap;

  @override
  State<_DiaryCard> createState() => _DiaryCardState();
}

class _DiaryCardState extends State<_DiaryCard> {
  /// 按住时整卡提亮一档：点下去立刻有反馈，不用等水波扩散——
  /// 点卡片是直接跳编辑页，只靠 splash 在安卓上几乎看不见。
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 卡片底不走 surfaceContainerLow：安卓开动态取色 / OLED 纯黑时它会和背景
    // 混成一片，卡片看不出那层淡色圆角底。用 onSurface 的 7% 叠在 surface 上，
    // 深浅主题、任何取色方案下都稳定有淡淡一层。
    final cardColor = Color.alphaBlend(
      colors.onSurface.withValues(alpha: ClickFeedback.cardBaseAlpha),
      colors.surface,
    );
    final pressedColor = Color.alphaBlend(
      colors.onSurface.withValues(alpha: ClickFeedback.cardPressedAlpha),
      cardColor,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: _pressed ? pressedColor : cardColor,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        animationDuration: ClickFeedback.cardDuration,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: _setPressed,
          // 颜色与时长全部取自 `ClickFeedback`，不跟 ThemeData 默认走
          // （安卓默认水波工厂是 InkSparkle，是触点炸星火而不是扩散圆环）。
          borderRadius: BorderRadius.circular(16),
          splashColor: colors.onSurface.withValues(
            alpha: ClickFeedback.splashAlpha,
          ),
          // 按住时的底色交给上面的 Material 变色，避免两层叠加。
          highlightColor: Colors.transparent,
          hoverColor: colors.onSurface.withValues(
            alpha: ClickFeedback.hoverAlpha,
          ),
          focusColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        widget.diary.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      fullDateLabel(widget.diary.dateTime),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                if (widget.diary.excerpt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    widget.diary.excerpt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (widget.diary.images.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DiaryImageStrip(
                    paths: widget.diary.images,
                    title: widget.diary.displayTitle,
                  ),
                ],
                if (widget.animeTitle.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  // 番剧放最下一行、右对齐：跟左侧标题和正文错开，一眼看出写的是哪部。
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Icon(
                        Icons.movie_outlined,
                        size: 13,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          widget.animeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
