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
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/utils/kf_date.dart';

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
  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _monthKeys = {};
  final Map<String, GlobalKey> _cardKeys = {};

  late final ValueNotifier<DateTime> _visibleMonth = ValueNotifier(
    DateTime(DateTime.now().year, DateTime.now().month),
  );

  String _focusDate = '';
  String _keyword = '';
  bool _searching = false;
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
    LibraryStore.instance.addListener(_onLibraryChanged);
    _refreshMemories();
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

  void _syncMonthFromScroll() {
    if (_programmaticScroll || _sections.isEmpty || !_scroll.hasClients) {
      return;
    }
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    final top = viewport.localToGlobal(Offset.zero).dy;
    String? current;
    for (final section in _sections) {
      final ctx = _monthKeys[section.key]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null) continue;
      final dy = box.localToGlobal(Offset.zero).dy;
      if (dy <= top + 16) {
        current = section.key;
      } else {
        break;
      }
    }
    if (current == null) {
      current = _sections.first.key;
    }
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

  Future<void> _openEditor({DiaryEntry? diary, String? date}) async {
    await context.pushNamed(
      '/diaryEditor/',
      arguments: DiaryEditorArgs(diary: diary, date: date),
    );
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
      final years = today.year - (DateTime.tryParse(bubble.date)?.year ?? today.year);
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

    return Scaffold(
      appBar: SysAppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '搜索日记',
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _keyword = value),
              )
            : const Text('日记'),
        actions: [
          IconButton(
            tooltip: _searching ? '关闭搜索' : '搜索日记',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _keyword = '';
            }),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '新建日记',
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
                          // IntrinsicHeight 把日历的高度传给回忆卡，两者等高。
                          // 日历已按 6 行总高排版（行距固定、少行留空），高度恒定，
                          // 所以整张卡片不会随月份跳高跳低。
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(width: 296, child: calendar),
                                const SizedBox(width: 18),
                                Expanded(child: memoryCard),
                              ],
                            ),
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
                          focused: _focusDate == diary.date,
                          animeTitle: _animeTitle(diary),
                          onTap: () {
                            setState(() => _focusDate = diary.date);
                            _openEditor(diary: diary);
                          },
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
                // 外层 IntrinsicHeight 已给出有界高度，stretch 在这里安全，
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
                        // 外层 IntrinsicHeight 已给出有界高度，Spacer 安全。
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
                                  : accent.withValues(
                                      alpha: 0.28,
                                    ),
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
    // 下方留空。日历自身高度恒定，外层 IntrinsicHeight 量出的卡片高度也恒定。
    const rowHeight = 34.0;
    const gridHeight = rowHeight * 6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            onTap: onOpenFilter,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    monthTitle(month),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_drop_down,
                    size: 20,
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
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onDateSelected(ymd),
      child: SizedBox(
        height: rowHeight,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: hasDiary ? colors.secondaryContainer : null,
                borderRadius: BorderRadius.circular(7),
                border: isToday
                    ? Border.all(color: colors.primary, width: 1.2)
                    : selected
                    ? Border.all(color: colors.outline, width: 1)
                    : null,
              ),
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
          color: selected ? colors.secondaryContainer : colors.surfaceContainerHigh,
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _DiaryCard extends StatelessWidget {
  const _DiaryCard({
    super.key,
    required this.diary,
    required this.focused,
    required this.animeTitle,
    required this.onTap,
  });

  final DiaryEntry diary;
  final bool focused;
  final String animeTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: focused ? colors.primary : Colors.transparent,
                width: 1.2,
              ),
            ),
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
                        diary.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      dayMonthLabel(diary.dateTime),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                if (diary.excerpt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    diary.excerpt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (animeTitle.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.movie_outlined,
                        size: 13,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          animeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
