import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/scroll_shrink_scaffold.dart';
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
import 'package:acg_diary/utils/anime_season.dart';
import 'package:acg_diary/utils/image_decode.dart';
import 'package:acg_diary/utils/kf_date.dart';
import 'package:acg_diary/utils/page_memory.dart';
import 'package:acg_diary/utils/theme.dart';

/// 日历卡片的展开态：只在本次运行内记忆（切 tab、页面重建都不重置），
/// 但**不写盘** —— 应用重启后回到默认展开（用户 2026-11-26 明确要求）。
bool _calendarExpandedMemory = true;

/// 手动展开过之后是否「钉住展开」：跨 tab 重建保留一下，下次进来还是摊开的。
///
/// 注意这里只是「记住上次点过展开」，**不再代表永久锁死**：滑回顶端就自动解锁，
/// 跟手动画照旧（2026-12-05 用户要求，见 [_DiaryPageState._maybeReleaseCalendarPin]）。
bool _calendarPinnedOpenMemory = false;

/// 日记列表的滚动位置记在 [PageMemory] 里（键 `diary.offset`），只活在本次
/// 运行内，切 tab / 进二级页再回来不弹回顶部。

// ---------------------------------------------------------------- 日历置顶尺寸
//
// 竖屏把日历看成一块「会被滚动顶掉下边缘」的置顶区域，所以它的高度不能靠内容
// 自己撑，必须在排版前就是已知数（SliverPersistentHeader 的 max/minExtent）。
// 卡片内部全是写死的数字，这里按同一组数字算出来：
//   展开 = 外侧 8+8 + 卡片 12/14 + 标题行 36 + 2 + 星期行 16 + 2 + 网格 168 + 箭头槽 26
//   收起 = 外侧 8+8 + 卡片 8/8 + 标题行 36
// 改 `_FullMonthCalendar` 里的字号 / 行高 / 内边距时，这两个数要跟着改。
// （系统字体放大（textScaler ≠ 1）时标题行会变高，这两个数会偏小；本项目按 1.0 排。）
const double _calendarExpandedExtent = 292;
const double _calendarCollapsedExtent = 68;

/// 滚动把日历从全开收到底需要滚多远（292 - 68）。滚过这么多位移之后，
/// 「日历收起」就是滚动的自然结果，手动钉住的那个收起态可以安全解锁。
const double _calendarCollapseSpan =
    _calendarExpandedExtent - _calendarCollapsedExtent;

/// 年月标题行的高度：渐隐带只能从这条线以下开始。
/// 展开态内容自然高 = 标题行 36 + 2 + 星期行 16 + 2 + 网格 168 + 箭头槽 26
/// = 250；外套高度 292 = 外侧 8+8 + 内边距 12/14 + 250，改字号 / 行高要同步改。
const double _calendarTitleRow = 36;

/// 下边缘渐隐带的高度：差不多一行日期，太窄挡不住被切开的字。
const double _calendarFadeHeight = 44;

class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key});

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage>
    with SingleTickerProviderStateMixin {
  /// 「想看很久」的门槛：加入想看超过这么多天才进回忆。
  static const int _wantToWatchMemoryDays = 180;

  /// 一轮回忆拿几条。全摆出来太多，看完也记不住。
  static const int _memoryPerSession = 7;

  /// 同一类回忆最多占几个名额。内容池子薄时会自动放宽（见 `_refreshMemories`），
  /// 但只要还有别的类可出，就不让「等了 N 天」这种按条目数堆量的类别霸屏。
  static const int _maxPerKind = 2;

  /// 每条回忆停留多久，到点自动换下一条。
  static const Duration _memoryInterval = Duration(seconds: 7);

  /// 上次离开这一页时的滚动位置（进程内记忆，退出即清）。
  ///
  /// **必须建控制器时就喂给 `initialScrollOffset`**：切 tab 回来整页是重建的，
  /// 「先按 0 排一帧、等第一帧结束再 jumpTo」会先亮一帧「顶端 + 日历全展开」，
  /// 然后猛地跳到原来的位置 —— 看起来就是闪一下（2026-12-08 用户报的现象）。
  late final double _savedOffset = PageMemory.readOffset(_scrollMemoryKey) ?? 0;

  late final ScrollController _scroll =
      ScrollController(initialScrollOffset: _savedOffset);

  /// 滚动位置在 [PageMemory] 里的键（进程内记忆，退出即清）。
  static const String _scrollMemoryKey = 'diary.offset';

  /// 日历当前月份也记一份：位置接回来时月份跟着接回来，不然日历会先闪一下
  /// 「最新那个月」，等第一帧结束才校准（进程内记忆，退出即清）。
  static const String _monthMemoryKey = 'diary.visibleMonth';

  /// 滚动区视口的参照物：_syncMonthFromScroll 用它取 viewport 顶部，
  /// 判断哪个 Months 标题已经滚到顶上，从而把日历切到对应月份。
  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _monthKeys = {};
  final Map<String, GlobalKey> _cardKeys = {};

  /// 初始月份取最新一篇日记所在月，没有日记才退回今天。
  /// 会话 AX：原来写死 DateTime.now()，最新日记在旧月份时一打开就与列表错位。
  late final ValueNotifier<DateTime> _visibleMonth = ValueNotifier(
    _initialVisibleMonth(),
  );

  DateTime _initialVisibleMonth() {
    // 停在半路时用上次记下的月份；在顶端（或者没记过）就按原规则 ——
    // 列表顶端那个月才是「最新一篇所在月」，记下的月份可能停在别处。
    if (_savedOffset > 0) {
      final remembered = PageMemory.read<DateTime>(_monthMemoryKey);
      if (remembered != null) {
        return DateTime(remembered.year, remembered.month);
      }
    }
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

  /// 跳转/点日期引起的程序性滚动：期间不让滚动联动去改日历月份。
  bool _programmaticScroll = false;
  bool _newestFirst = GStorage.getSetting(AppSettings.diarySortNewest);
  int _memoryIndex = 0;

  /// 窄屏上顶部日历是否展开。默认展开，点箭头收起；
  /// 展开 / 折叠只在本次运行内记住（[_calendarExpandedMemory]），重启回默认展开。
  ///
  /// 注意：向下滚动时日历会被顶掉下边缘、收到 [_calendarCollapsedExtent] 高，
  /// 那属于滚动状态，不改这个值。
  bool _calendarExpanded = _calendarExpandedMemory;

  /// 手动点箭头之后「临时钉住」的状态：
  /// `null` = 没手动干预，完全跟手（滚动决定展开多少）；
  /// `true` = 钉住展开，滚下去也不收 —— 滑回顶端自动解锁；
  /// `false` = 钉住收起，滚回顶端也保持收起 —— 滚过 [_calendarCollapseSpan] 自动解锁。
  ///
  /// 2026-12-05 用户要求：手动展开 / 折叠只影响当下这一段，一旦滑到顶（或滑到
  /// 「滚动本来就会把日历收到底」的位置）就交还给滚动。之前收起时把 maxExtent
  /// 一路压到 68 且再也不还原，导致之后不管怎么滑都不会再有动画。
  bool? _calendarPinned = _calendarPinnedOpenMemory ? true : null;

  /// 高度动画正在播。播的时候 minExtent 跟 maxExtent 相等，滚动位移啃不动它，
  /// 日历才有得「长出来 / 缩回去」；播完才按 [_calendarPinned] 接管。
  bool _calendarAnimating = false;

  /// 置顶日历此刻实际占的高度（由 `_CalendarHeaderDelegate` 在排版时写入）。
  /// 月份联动要拿「日历下边缘」当参照线，所以得知道它是 292 还是已经收到 68。
  /// 初值按当前展开状态给，别写死 68 —— 否则页面重建后第一帧就被当成「收起着」，
  /// 点一下箭头会去补偿一段根本不存在的位移。
  late double _headerVisibleExtent = _initialHeaderExtent();

  /// 首帧日历占多高。
  ///
  /// 位置已经被 [_savedOffset] 接回来了，可见高度就按同一个位移反推 ——
  /// 一律按「展开 292」算的话，位置在中段时第一帧会把日历当成全开的，
  /// 月份联动也会拿错的参照线去比。
  double _initialHeaderExtent() {
    if (_calendarPinned == true) return _calendarExpandedExtent;
    if (_calendarPinned == false) return _calendarCollapsedExtent;
    // `_calendarExpanded` 记的是「用户上一次手动选的是展开还是收起」，
    // 滚动收缩期间它一直是 true，所以只能当上限，不能直接当可见高度。
    final upper = _calendarExpanded
        ? _calendarExpandedExtent
        : _calendarCollapsedExtent;
    return (_calendarExpandedExtent - _savedOffset).clamp(
      _calendarCollapsedExtent,
      upper,
    );
  }

  /// 日历高度动画：0 = 收起（68），1 = 展开（292）。
  /// 单独用控制器而不是隐式动画，是因为「滚动顶到收起态再点展开」这一路里
  /// maxExtent 本来就是 292（只是被 scroll offset 啃掉了），隐式动画的终点没变、
  /// 不会重播，卡片会「砰」地弹开。所以展开前先把值对齐到「当前可见高度」那一格，
  /// 再从那儿 0 → 1 播一遍。
  ///
  /// 这个值只驱动 maxExtent，**不碰滚动位移**：日历长出来的同时列表被它一起
  /// 往下推（用户 2026-12-03 定：要手风琴，不要「盖住列表」）。
  late final AnimationController _calendarAnim;

  /// 第几段高度动画。连着点两下时，上一段的收尾回调靠它作废。
  int _calendarAnimId = 0;

  /// 当前是不是竖屏（每次 build 刷新）。滚动监听、跳转这些地方在 build 之外跑，
  /// 不适合再去查 `MediaQuery`（那会注册继承依赖），所以缓存一份。
  bool _portrait = true;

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
    _calendarAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: _calendarExpandedMemory ? 1.0 : 0.0,
    );
    _scroll.addListener(_syncMonthFromScroll);
    _scroll.addListener(_rememberScrollPosition);
    _scroll.addListener(_maybeReleaseCalendarPin);
    LibraryStore.instance.addListener(_onLibraryChanged);
    _refreshMemories();
    // 滚动位置在控制器创建时就已经接上了（见 [_savedOffset]），这里只补一步：
    // 日历月份默认取「最新一篇日记所在月」，位置在中段时和列表对不上，
    // 等第一帧排完按实际位置校准一次。
    _syncMonthOnRestore();
  }

  @override
  void dispose() {
    _calendarAnim.dispose();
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

  /// 位置接回来之后，把日历月份对到列表真正停的那一段。
  ///
  /// 月份初始值取的是「最新一篇日记所在月」，滚在中段时两者对不上；等第一帧
  /// 排完再按 render box 的实际位置算一次（[`_syncMonthFromScroll`]）。
  void _syncMonthOnRestore() {
    if (_savedOffset <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 懒加载列表首帧是按已建出来的那几条估总高度的，偶尔会把位置夹小一截；
      // 只在真的对不上时补跳一次（正常情况 initialScrollOffset 已经摆好了，
      // 这里一次都不会动，所以不会再闪）。
      if (_scroll.hasClients && _scroll.position.maxScrollExtent > 0) {
        final target = _savedOffset.clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
        if ((_scroll.offset - target).abs() > 0.5) _scroll.jumpTo(target);
      }
      _syncMonthFromScroll();
    });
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

  /// 手动钉住的展开 / 收起只是「临时的」：一旦滚到日历本来就会是那个高度的位置，
  /// 就解锁、把控制权还给滚动（2026-12-05 用户要求的三条路径）。
  ///
  /// - 钉住展开：**滑回顶端**解锁。此刻可见高度本来就是 292，解锁不跳；之后往下滑
  ///   就重新跟着滚动收起。
  /// - 钉住收起：**滚过 [_calendarCollapseSpan]** 解锁。此刻滚动本来也把它收在 68，
  ///   解锁不跳；之后往上滑就重新跟着滚动展开。在顶端点的折叠，下滚到那一段再
  ///   往上滑，动画同样会回来。
  ///
  /// 解锁点都挑在「解锁前后可见高度一样」的位置，所以不会出现跳动。
  void _maybeReleaseCalendarPin() {
    final pinned = _calendarPinned;
    if (pinned == null || _programmaticScroll || _calendarAnimating) return;
    if (!_scroll.hasClients) return;
    final offset = _scroll.offset;
    final release = pinned
        ? offset <= 0.5
        : offset >= _calendarCollapseSpan - 0.5;
    if (!release) return;
    // 滚动通知有时发生在排版阶段（位移被夹回范围时会再发一次），
    // 直接 setState 会撞「build/layout 期间 setState」，推到这一帧结束再改。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _calendarPinned != pinned || _programmaticScroll) return;
      setState(() {
        _calendarPinned = null;
        if (pinned) _calendarPinnedOpenMemory = false;
      });
    });
  }

  void _syncMonthFromScroll() {
    if (_programmaticScroll || _sections.isEmpty || !_scroll.hasClients) {
      return;
    }
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    // 竖屏的日历挪进了滚动区、当置顶 sliver：它盖住的那一截也是「看不见的
    // 列表」，参照线要落在日历下边缘，而不是视口顶上。横屏日历仍在滚动区外，
    // 视口顶就是下边缘。
    final inPortrait = _portrait;
    final headerExtent = inPortrait ? _headerVisibleExtent : 0.0;
    final top = viewport.localToGlobal(Offset.zero).dy + headerExtent;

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
      PageMemory.write(_monthMemoryKey, month);
    }
  }

  Future<void> _jumpToMonth(DateTime month) async {
    _visibleMonth.value = DateTime(month.year, month.month);
    PageMemory.write(_monthMemoryKey, DateTime(month.year, month.month));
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
        // 竖屏的日历是置顶 sliver，滚动之后会盖住视口顶端 68dp。`alignment: 0`
        // 只认视口顶，会把月份标题藏到日历底下；按「日历收起来时的高度」折算成
        // 视口比例，让标题正好落在日历下边缘（以前日历在滚动区外，等价于 0）。
        final viewportHeight = _viewportKey.currentContext?.size?.height ?? 0;
        // 钉住展开时日历一直占满 292，标题得让到它下边缘，否则会藏在整月
        // 日历底下（跟手收缩时才按 68 算）。
        final pinnedHeight = _calendarPinned == true
            ? _calendarExpandedExtent
            : _calendarCollapsedExtent;
        final alignment = _portrait && viewportHeight > 0
            ? (pinnedHeight / viewportHeight).clamp(0.0, 1.0)
            : 0.0;
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: alignment,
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
    _precacheDiaryCover(diary);
    await context.pushNamed('/diaryDetail/${diary.id}');
    if (!mounted) return;
    setState(() {});
  }

  /// 点开这一篇之前，把它的大图先按详情页的尺寸解进内存。
  ///
  /// 详情页的单图按「内容宽度 × dpr」解码（见 `imageDecodeWidth`），转场只有
  /// 300 ms 上下，等它自己解第一帧就掉了；先预热，目标页拿到的是已经解好、
  /// 已经上传成纹理的图。
  void _precacheDiaryCover(DiaryEntry diary) {
    // 多图走九宫格，格子小、解码不贵，不值得预热。
    if (diary.images.length != 1) return;
    // 与详情页排版一致：内容宽度 = 屏宽 - 左右各 16，再夹到 760。
    final width = min(MediaQuery.sizeOf(context).width - 32, 760.0);
    precacheLocalImage(context, diary.images.first, width);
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
          kind: _MemoryKind.diaryAnniversary,
          tag: '$years 年前的今天',
          title: diary.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 ${date.day} 日 · 日记',
          quote: diary.excerpt,
          // 日记自己的配图最贴近「那一天」，比借关联番的封面更合适；
          // 没配图才退回番剧封面，两样都没有就由卡片画日期牌。
          coverUrl: diary.images.isNotEmpty
              ? diary.images.first
              : (linked.isEmpty ? '' : linked.first.coverSource),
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
          kind: _MemoryKind.wantToWatch,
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
          kind: _MemoryKind.oldReview,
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
          kind: _MemoryKind.finishAnniversary,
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

    // ⑤ 随机一篇往年日记：不限月日，日常也有一条不属于「等了 N 天」的内容。
    // 种子用「年份 + 年内第几天」，同一天固定同一条、跨天自动换；不能用
    // 实例的 _random，否则每次重建都换一篇，卡片会一直乱跳。
    final oldDiaries = store.allDiaries
        .where((diary) => diary.dateTime.year < today.year)
        .toList();
    if (oldDiaries.isNotEmpty) {
      final dayOfYear = today.difference(DateTime(today.year)).inDays;
      final seed = Random(today.year * 1000 + dayOfYear);
      final diary = oldDiaries[seed.nextInt(oldDiaries.length)];
      final date = diary.dateTime;
      final linked = diary.linkedAnimeKeys
          .map(store.animeByKey)
          .whereType<AnimeEntry>()
          .toList();
      items.add(
        _MemoryItem(
          kind: _MemoryKind.randomDiary,
          tag: '${today.year - date.year} 年前的日记',
          title: diary.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 ${date.day} 日 · 日记',
          quote: diary.excerpt,
          coverUrl: diary.images.isNotEmpty
              ? diary.images.first
              : (linked.isEmpty ? '' : linked.first.coverSource),
          diaryDate: diary.date,
        ),
      );
    }

    // ⑥ 开播周年：`airDate` 同月同日的老番。
    // `2000-11-11` 是 Bangumi 给「未定档」的占位日期，不能当成真开播日。
    for (final entry in store.allAnime) {
      if (entry.airDate.isEmpty || entry.airDate == '2000-11-11') continue;
      final date = DateTime.tryParse(entry.airDate);
      if (date == null) continue;
      if (date.month != today.month || date.day != today.day) continue;
      final years = today.year - date.year;
      if (years <= 0) continue;
      items.add(
        _MemoryItem(
          kind: _MemoryKind.airAnniversary,
          tag: '开播 $years 周年',
          title: entry.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 ${date.day} 日 · 开播',
          quote: '',
          coverUrl: entry.coverSource,
          entryKey: entry.key,
        ),
      );
    }

    // ⑦ 往年这一季在放送：`airDate` 与今天同一季（1-3 冬 / 4-6 春 / 7-9 夏 /
    // 10-12 秋，跟时间表页同一套口径），但年份更早。
    //
    // ⑦⑧ 是专门用来稀释「等了 N 天」的：它们**不要求同月同日**，只要番剧是
    // 往年同一季的，一年里有三个月都出得来，不像周年类那样一年只亮一天。
    final season = getSeasonStringByMonth(today.month);
    final seasonIndex = (today.month - 1) ~/ 3;
    for (final entry in store.allAnime) {
      if (entry.airDate.isEmpty || entry.airDate == '2000-11-11') continue;
      final date = DateTime.tryParse(entry.airDate);
      if (date == null) continue;
      final years = today.year - date.year;
      if (years <= 0) continue;
      if ((date.month - 1) ~/ 3 != seasonIndex) continue;
      items.add(
        _MemoryItem(
          kind: _MemoryKind.seasonAiring,
          tag: '$years 年前的$season季在放送',
          title: entry.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 · 开播',
          quote: '',
          coverUrl: entry.coverSource,
          entryKey: entry.key,
        ),
      );
    }

    // ⑧ 往年这一季你在看：`startDate` 落在往年同一季。
    // 用「开始看」的日期而不是看完 —— 跨年番很多是冬天开看、春天才看完。
    for (final entry in store.allAnime) {
      if (entry.startDate.isEmpty) continue;
      // 还是「想看」的不算「你在看」，哪怕有残留的开始日期。
      if (entry.status == AnimeStatus.wantToWatch) continue;
      final date = DateTime.tryParse(entry.startDate);
      if (date == null) continue;
      final years = today.year - date.year;
      if (years <= 0) continue;
      if ((date.month - 1) ~/ 3 != seasonIndex) continue;
      items.add(
        _MemoryItem(
          kind: _MemoryKind.seasonWatching,
          tag: '$years 年前的$season季你在看',
          title: entry.displayTitle,
          meta: '${date.year} 年 ${date.month} 月 ${date.day} 日 · 开看',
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

  /// 抽本轮要展示的回忆（最多 [_memoryPerSession] 条）。
  ///
  /// 候选内容没变就沿用上一轮（包括当前看到第几条），只有日记 / 档案真的
  /// 变了才重新洗牌——否则每次 setState 都会换一套，看着像在乱跳。
  ///
  /// 取样**按来源分类保底**：每一类先占一个名额，再把剩下的名额随机补满。
  /// 以前是整个池子一起 `shuffle`，「等了 N 天」按条目数能堆几十条，五张卡
  /// 基本全是它，周年日记 / 旧简评根本抽不到。
  void _refreshMemories() {
    final all = _memoryItems();
    final signature = all
        .map((item) => '${item.tag}\u0001${item.title}\u0001${item.meta}')
        .join('\u0002');
    if (signature == _memorySignature && _memories.isNotEmpty) return;
    _memorySignature = signature;

    final byKind = <_MemoryKind, List<_MemoryItem>>{};
    for (final item in all) {
      byKind.putIfAbsent(item.kind, () => []).add(item);
    }
    final kinds = byKind.keys.toList()..shuffle(_random);

    final picked = <_MemoryItem>[];
    final rest = <_MemoryItem>[];
    final seen = <String>{};
    for (final kind in kinds) {
      final list = List<_MemoryItem>.of(byKind[kind]!)..shuffle(_random);
      if (picked.length >= _memoryPerSession) {
        rest.addAll(list);
        continue;
      }
      // 同一部番可能在「等了 N 天」和「开播周年」各出一条，同一篇日记也可能
      // 同时命中「N 年前的今天」和「随机往年日记」——只留先到的那张。
      _MemoryItem? chosen;
      for (final item in list) {
        if (seen.add(item.dedupeKey)) {
          chosen = item;
          break;
        }
      }
      chosen ??= list.first;
      picked.add(chosen);
      for (final item in list) {
        if (!identical(item, chosen)) rest.add(item);
      }
    }

    rest.shuffle(_random);
    // 补满剩余名额时也带上「同类最多 [_maxPerKind] 条」的限制：保底只保证每类
    // 出现一次，剩下 3~5 个名额以前是整池乱补，「等了 N 天」一多又会占回去。
    final perKind = <_MemoryKind, int>{};
    for (final item in picked) {
      perKind[item.kind] = (perKind[item.kind] ?? 0) + 1;
    }
    final overflow = <_MemoryItem>[];
    for (final item in rest) {
      if (picked.length >= _memoryPerSession) break;
      final count = perKind[item.kind] ?? 0;
      if (count >= _maxPerKind) {
        overflow.add(item);
        continue;
      }
      perKind[item.kind] = count + 1;
      picked.add(item);
    }
    // 池子本身不够（比如库里只有一两年数据），再把限制放开凑满卡片数。
    for (final item in overflow) {
      if (picked.length >= _memoryPerSession) break;
      picked.add(item);
    }
    picked.shuffle(_random);

    _memories = picked;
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
    final theme = Theme.of(context);
    final items = _listItems;
    final memories = _memories;
    final memoryIndex = memories.isEmpty
        ? 0
        : _memoryIndex.clamp(0, memories.length - 1);
    // 横屏 / 竖屏分流只看方向，不加宽度断点、不判设备类型（用户 2026-11-26 定）。
    // 手机与平板的细分适配留到后面单独做，这里按同一套排。
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    _portrait = !landscape;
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

    // 顶栏高度交给 ScrollShrinkScaffold：展开 72，列表下滑时收到 56
    // （2026-12-05 用户要求，五个主 tab 页统一）。
    return ScrollShrinkScaffold(
      // 位置接回来了，顶栏第一帧就该是收起态，不然会先亮一帧全高的栏。
      initialScrollPixels: _savedOffset,
      title: _searching
          ? TextField(
              autofocus: true,
              // 工具栏抬到 72 了，输入框的字也跟着抬一档，不然显得很小。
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
        // 但搜索激活后标题位是输入框，360 宽下被两个 action 挤得太窄，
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
      floatingActionButton: FloatingActionButton(
        tooltip: '新建日记',
        shape: const CircleBorder(),
        onPressed: () => _openEditor(),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          // 横屏：日历在左、回忆卡在右，合成顶部一张卡常驻（与电脑版同款）。
          // 竖屏的日历不在这里 —— 它进了滚动区当置顶 sliver，见下面的
          // SliverPersistentHeader。
          if (landscape)
            ValueListenableBuilder<DateTime>(
              valueListenable: _visibleMonth,
              builder: (context, month, _) => _calendarCard(
                _calendar(month, expanded: true, showToggle: false),
                expanded: true,
                landscapeHeader: memoryCard,
              ),
            ),
          // 回忆卡挪进滚动区最前面：跟日记列表一起向上滚走。
          Expanded(
            // 滚动联动的参照线（与 Windows 同款）：_syncMonthFromScroll
            // 用这个 viewport 顶部判断哪个 Months 标题已滚到顶上。
            child: KeyedSubtree(
              key: _viewportKey,
              child: CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    // 竖屏的日历进了滚动区：置顶（pinned）+ 下边缘随滚动被顶掉。
                    // 滚到位移把 maxExtent 吃到 minExtent 之后就钉住不再收，
                    // 效果等同「收缩到收起态高度后保持置顶」。
                    if (!landscape)
                      ValueListenableBuilder<DateTime>(
                        valueListenable: _visibleMonth,
                        builder: (context, month, _) => AnimatedBuilder(
                          animation: _calendarAnim,
                          builder: (context, _) {
                            // 动画播放期间 maxExtent 由控制器给；不播的时候回到
                            // 「基准高度」：钉住收起 = 68，其余情况 = 292。
                            // 以前这里一律取 `_calendarExtentAt(动画值)`，于是手动
                            // 收起后 maxExtent 就永久停在 68，之后不管怎么滚都不会
                            // 再展开（2026-12-05 用户报的「点过一次就不再有动画」）。
                            final baseMax = _calendarPinned == false
                                ? _calendarCollapsedExtent
                                : _calendarExpandedExtent;
                            final maxExtent = _calendarAnimating
                                ? _calendarExtentAt(_calendarAnim.value)
                                : baseMax;
                            return SliverPersistentHeader(
                              pinned: true,
                              delegate: _CalendarHeaderDelegate(
                                maxExtent: maxExtent,
                                // 动画中 / 钉住展开时 minExtent 等于 maxExtent：
                                // 滚动位移啃不动它，日历才有得长出来、或者一直摊着。
                                minExtent:
                                    (_calendarAnimating || _calendarPinned == true)
                                        ? maxExtent
                                        : _calendarCollapsedExtent,
                                calendar: _calendar(
                                  month,
                                  expanded: true,
                                  showToggle: true,
                                ),
                                calendarNoToggle: _calendar(
                                  month,
                                  expanded: true,
                                  showToggle: false,
                                ),
                                collapsedCalendar: () => _calendar(
                                  month,
                                  expanded: false,
                                  showToggle: true,
                                ),
                                background: theme.scaffoldBackgroundColor,
                                cardColor:
                                    theme.colorScheme.surfaceContainerLow,
                                onExtent: (value) =>
                                    _headerVisibleExtent = value,
                              ),
                            );
                          },
                        ),
                      ),
                    // 竖屏的回忆卡留在滚动区最前面，跟日记列表一起向上滚走；
                    // 横屏它已经在顶部右半边了，这里不再重复放一份。
                    if (!landscape)
                      SliverToBoxAdapter(
                        child: Padding(
                          // 手机上左右留 16dp，跟下面的日记列表卡片对齐；回忆卡自己
                          // 是带底色的 Material，不需要再套一层 TonalCard。
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: SizedBox(
                            // 给个高度让封面（3:4，跟着内高走）有得撑。不能写死：
                            // 矮屏（如 360x640）上固定高度会把整页顶出 RenderFlex 溢出。
                            // 按屏高 23% 取，夹在 112~190（360x800 上就是 184dp）。
                            height: (MediaQuery.sizeOf(context).height * 0.23)
                                .clamp(112.0, 190.0)
                                .toDouble(),
                            child: memoryCard,
                          ),
                        ),
                      ),
                    if (items.isEmpty)
                      // 空状态铺满剩下的高度。
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _emptyState(context),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                        sliver: SliverList.builder(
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
                  ],
                ),
            ),
          ),
        ],
      ),
    );
  }

  /// 一颗日历：竖屏两种（展开 / 收起）都从这儿出，保证除 `expanded` 外完全一致。
  /// 横屏强制展开 —— 右边回忆卡的高度要拿日历去撑，一收起来右卡就塌成一条；
  /// 把手在横屏也白占 26dp，干脆不画（`showToggle: false`）。
  ///
  /// `showToggle` 由调用方传进来，不在内部查 `MediaQuery`：收起态那份日历是在
  /// sliver 排版过程中才构建的，那里不适合注册继承依赖。
  Widget _calendar(
    DateTime month, {
    required bool expanded,
    required bool showToggle,
  }) {
    return _FullMonthCalendar(
      month: month,
      diaryDates: LibraryStore.instance.diaryDates,
      selectedDate: _focusDate,
      expanded: expanded,
      showToggle: showToggle,
      onToggleExpanded: _toggleCalendarManually,
      onOpenFilter: _openFilterPanel,
      onDateSelected: (date) => _jumpToDate(date),
    );
  }

  /// 日历卡的外壳：外侧 16 / 8 的留白 + TonalCard。
  /// 收起态只剩一行年月标题，上下 8 就够呼吸，比展开态再省 4dp。
  Widget _calendarCard(
    Widget calendar, {
    required bool expanded,
    Widget? landscapeHeader,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TonalCard(
        padding: expanded
            ? const EdgeInsets.fromLTRB(14, 12, 14, 14)
            : const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: landscapeHeader == null
            ? calendar
            : _landscapeHeader(calendar, landscapeHeader),
      ),
    );
  }

  /// 日历上的箭头（手动展开 / 收起）。
  ///
  /// 用户 2026-12-03 定：点箭头 = 手风琴 —— 日历长出来 / 缩回去时，下面的列表
  /// 跟着一起被推开 / 收回来（各 224dp），既不「跳一下」，也不许点了没反应。
  void _toggleCalendarManually() {
    // 摊着还是收着，只认屏幕上真实的可见高度。`_calendarExpanded` 是「用户有没有
    // 手动收起过」的标志位，滚动收缩期间它一直是 true，拿它反转会让下方的收起态
    // 被当成「收起」→ 点了没反应（用户两次报过这个）。
    final expandedNow = _headerVisibleExtent >= _calendarExpandedExtent - 0.5;
    final expand = !expandedNow;

    // 展开前先把「maxExtent / 滚动位移 / 动画值」对齐到当前这一帧。
    // 被滚动顶掉的时候 maxExtent 其实还是 292，可见高度只剩 68：直接改 minExtent
    // 会「砰」地弹开（没有动画可播）；而把 maxExtent 从 292 压到 68 又不动 offset
    // 的话，滚动位置会在一帧内被顶出可滚动范围、再被硬夹一次 —— 用户 2026-12-03
    // 报的「第一次点展开，下面的列表不跟着动」就是这一下。
    // 对齐之后动画从「当前可见高度」走到 292，列表被日历的增量原样推开。
    if (expand && _scroll.hasClients) {
      // 基准高度：钉住收起时是 68，其余（跟手 / 钉住展开）是 292。
      final maxNow = _calendarAnimating
          ? _calendarExtentAt(_calendarAnim.value)
          : (_calendarPinned == false
              ? _calendarCollapsedExtent
              : _calendarExpandedExtent);
      final visible = _headerVisibleExtent.clamp(
        _calendarCollapsedExtent,
        maxNow,
      );
      final drop = maxNow - visible;
      _calendarAnim.value =
          (visible - _calendarCollapsedExtent) /
          (_calendarExpandedExtent - _calendarCollapsedExtent);
      if (drop > 0.5) {
        _programmaticScroll = true;
        final position = _scroll.position;
        final to = (position.pixels - drop).clamp(
          0.0,
          position.maxScrollExtent,
        );
        if ((to - position.pixels).abs() > 0.5) _scroll.jumpTo(to);
      }
    }

    setState(() {
      _calendarExpanded = expand;
      _calendarExpandedMemory = expand;
      // 动画期间一律钉住（minExtent = maxExtent）：可见高度就等于 maxExtent，
      // 滚动位移啃不动它，日历才有得「长出来」。落地才按 [_calendarPinned] 接管。
      _calendarAnimating = true;
    });

    _programmaticScroll = true;
    final id = ++_calendarAnimId;
    _calendarAnim
        .animateTo(expand ? 1.0 : 0.0, curve: Curves.easeOutCubic)
        .whenCompleteOrCancel(() {
          // 连着点两下时，上一段的收尾回调会晚一步跑，别让它把这一段的 pin
          // 状态清掉。
          if (!mounted || id != _calendarAnimId) return;
          _programmaticScroll = false;
          setState(() {
            _calendarAnimating = false;
            // 钉住只钉「当下这一段」：
            // - 展开 → 钉住展开，滑回顶端时 [_maybeReleaseCalendarPin] 自动解锁；
            // - 收起 → 如果此刻已经在「滚动本来就会把日历收到底」的位置（位移
            //   够大），干脆不钉，往上滑立刻就能重新展开（用户要求 ②）；否则钉
            //   住收起，滚过那一段之后再解锁。
            final deepEnough = _scroll.hasClients &&
                _scroll.offset >= _calendarCollapseSpan - 0.5;
            _calendarPinned = expand ? true : (deepEnough ? null : false);
            _calendarPinnedOpenMemory = _calendarPinned == true;
          });
        });
  }

  /// 动画值 t（0 = 收起，1 = 展开）对应的 maxExtent。delegate 用的是同一条线。
  double _calendarExtentAt(double t) =>
      _calendarCollapsedExtent +
      (_calendarExpandedExtent - _calendarCollapsedExtent) * t;

  /// 横屏顶部行：左列整月日历（296 宽），右列回忆卡铺满剩余宽度。
  ///
  /// 回忆卡高度不能靠 `IntrinsicHeight` 去对齐日历：量 intrinsic 会向下问到
  /// 回忆卡里的封面组件 `EntryCover`，而它内部是 `LayoutBuilder`，Flutter 明确
  /// 不允许 `LayoutBuilder` 回答 intrinsic 查询 —— debug 下直接断言失败
  /// （RenderBox was not laid out），release 剥掉断言才看不出来。
  /// 这里改用 `Stack`：`Row` 先按日历定出高度，再 `Positioned.fill` 铺满同高。
  Widget _landscapeHeader(Widget calendar, Widget memoryCard) {
    // 与电脑版同一组数字：日历 296 + 间隔 18。
    const calendarWidth = 296.0;
    const gap = 18.0;
    return Stack(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: calendarWidth, child: calendar),
            const SizedBox(width: gap),
          ],
        ),
        Positioned.fill(left: calendarWidth + gap, child: memoryCard),
      ],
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

/// 回忆卡的来源。取样时按类保底，避免某一类把名额全占了。
enum _MemoryKind {
  /// ① 同月同日的旧日记。
  diaryAnniversary,

  /// ② 想看很久。
  wantToWatch,

  /// ③ 往年简评。
  oldReview,

  /// ④ 看完周年。
  finishAnniversary,

  /// ⑤ 随机一篇往年日记（不限月日）。
  randomDiary,

  /// ⑥ 开播周年。
  airAnniversary,

  /// ⑦ 往年同一季在放送的番（不限月日，全年三个月都有货）。
  seasonAiring,

  /// ⑧ 往年同一季开始看的番。
  seasonWatching,
}

class _MemoryItem {
  const _MemoryItem({
    required this.kind,
    required this.tag,
    required this.title,
    required this.meta,
    required this.quote,
    this.coverUrl = '',
    this.diaryDate,
    this.entryKey,
  });

  final _MemoryKind kind;
  final String tag;
  final String title;
  final String meta;
  final String quote;
  final String coverUrl;
  final String? diaryDate;
  final String? entryKey;

  /// 去重用：同一部番 / 同一篇日记只让一张卡出现。
  String get dedupeKey => diaryDate ?? entryKey ?? title;
}

/// 日记类回忆没有配图时的占位：一页「日历牌」。
///
/// 只画 月 / 日 / 年 三行，日号最大，和左列 3:4 的槽位刚好贴合。
/// 以前这里是一颗 `movie_outlined`，可它说的是番剧，放在日记卡上答非所问。
class _DiaryDatePlate extends StatelessWidget {
  const _DiaryDatePlate({required this.date, required this.accent});

  final String date;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parsed = DateTime.tryParse(date);
    if (parsed == null) {
      // 日期坏了也不抛错，退回一个中性的本子图标。
      return ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
        child: Center(
          child: Icon(
            Icons.menu_book_outlined,
            size: 24,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return ColoredBox(
      color: accent.withValues(alpha: 0.10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '${parsed.month} 月',
            style: theme.textTheme.bodySmall?.copyWith(color: accent),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${parsed.day}',
              style: theme.textTheme.displaySmall?.copyWith(
                color: accent,
                fontWeight: FontWeight.w700,
                height: 1.05,
              ),
            ),
          ),
          Text(
            '${parsed.year}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: accent.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );
  }
}

/// 回忆卡的引言区：「那年你写下：」+ 正文。
///
/// 卡片高度是定死的（窄屏 210、安卓按屏高百分比），而字体会随系统字号放大，
/// 原来写死 4 行会在矮卡上直接把卡片撑破（`BOTTOM OVERFLOWED BY 54 PIXELS`）。
/// 所以这里按**真实剩余高度**算能放几行：
///
/// * 上限 [_maxLines] 行（规范：引言最多 4 行）；
/// * 高度不够先收行数；连「标签 + 2 行」都放不下就丢掉标签，把高度全给正文；
/// * 连 1 行都放不下才整块不显示。
class _MemoryQuote extends StatelessWidget {
  const _MemoryQuote({
    required this.text,
    required this.labelColor,
    required this.textColor,
  });

  final String text;
  final Color labelColor;
  final Color textColor;

  /// 引言最多显示几行 —— 再长也只到 [TextOverflow.ellipsis]。
  static const int _maxLines = 4;

  /// 标签与正文之间的间距。
  static const double _labelGap = 4;

  @override
  Widget build(BuildContext context) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final labelStyle =
        (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(
          color: labelColor,
        );
    final textStyle =
        (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14)).copyWith(
          color: textColor,
          height: 1.5,
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        final height = constraints.maxHeight;
        // 理论上这里总是有界（父级是 Expanded），留个兜底防 intrinsic 查询。
        if (!height.isFinite) return _body(textStyle, _maxLines);

        final labelHeight = _lineHeight('那年你写下：', labelStyle, scaler, width);
        final lineHeight = _lineHeight('国', textStyle, scaler, width);
        if (lineHeight <= 0) return const SizedBox.shrink();

        // 有标签时正文还能放几行。
        final withLabel = ((height - labelHeight - _labelGap) / lineHeight)
            .floor();
        if (withLabel >= 2) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '那年你写下：',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: labelStyle,
              ),
              const SizedBox(height: _labelGap),
              _body(textStyle, withLabel.clamp(1, _maxLines)),
            ],
          );
        }

        // 标签挤掉正文一大截时不要那行标签，把高度全留给正文。
        final bare = (height / lineHeight).floor();
        if (bare < 1) return const SizedBox.shrink();
        return _body(textStyle, bare.clamp(1, _maxLines));
      },
    );
  }

  Widget _body(TextStyle style, int lines) {
    return Text(
      text,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  /// 量一行文字的实际高度。用 [TextPainter] 而不是 `fontSize × height`，
  /// 才能把系统字号缩放（[MediaQuery.textScalerOf]）和字体真实行高算进去。
  static double _lineHeight(
    String sample,
    TextStyle style,
    TextScaler scaler,
    double maxWidth,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: sample, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout(maxWidth: maxWidth);
    final height = painter.height;
    painter.dispose();
    return height;
  }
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
    // 左列封面：有图就用图；日记类（①⑤）没图时画一张日期牌，比一颗电影
    // 图标更能说明这是哪一天；番剧类（②③④⑥）没封面仍用电影图标。
    final Widget cover = hasCover
        ? EntryCover(url: item.coverUrl)
        : item.diaryDate != null
        ? _DiaryDatePlate(date: item.diaryDate!, accent: accent)
        : ColoredBox(
            color: colors.surfaceContainerHighest,
            child: Icon(
              Icons.movie_outlined,
              size: 24,
              color: colors.onSurfaceVariant,
            ),
          );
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
              // 封面是「跟着内高走」的 3:4，内边距从 14 收到 10，图片上、
              // 下、左三边等距 10，同时也把图撑高（360x800 上 156 → 164）。
              padding: const EdgeInsets.all(10),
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
                      child: cover,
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
                            // 胶囊宽度跟着右列走，标签再长也只占一行（⑦⑧ 这类
                            // 「3 年前的秋季你在看」比以前的标签长）。
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                        // 引言吃掉页眉与圆点之间的全部空间：卡高是定死的、
                        // 字体还会随系统字号放大，写死行数会撑破卡片，交给
                        // [_MemoryQuote] 按真实剩余高度算。
                        Expanded(
                          child: _MemoryQuote(
                            text: item.quote,
                            labelColor: accent,
                            textColor: titleColor,
                          ),
                        ),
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

/// 竖屏顶部的日历 sliver：`pinned` 置顶，向下滚动时下边缘跟着内容一起上移。
///
/// 高度不用内容撑 —— sliver 的 max / minExtent 必须在排版前就是已知数，所以按
/// [_calendarExpandedExtent] / [_calendarCollapsedExtent] 两个常量裁。
///
/// **卡片本身的高度就是可见高度**（不是把整张卡片塞进一个更矮的窗口里硬切）：
/// 外框 `SizedBox(height: 可见高)` 压着 `TonalCard`，卡片内容按自己的自然高度
/// 排版、多出来的部分由卡片自己的 `Clip.antiAlias` 连圆角一起裁掉。这样不管收
/// 到多矮，下边缘永远是圆角（用户 2026-12-03 明确要求），配一条底部渐隐带，
/// 就不会出现「一行日期被直线削掉一半」的硬切口。
/// 收到 minExtent 后钉住不动，此后列表继续从它下面滚过去。
class _CalendarHeaderDelegate extends SliverPersistentHeaderDelegate {
  _CalendarHeaderDelegate({
    required this.maxExtent,
    required this.minExtent,
    required this.calendar,
    required this.calendarNoToggle,
    required this.collapsedCalendar,
    required this.background,
    required this.cardColor,
    required this.onExtent,
  });

  @override
  final double maxExtent;

  /// 钉住展开时等于 [maxExtent]：滚动位移再也啃不动，一直摊着整月。
  @override
  final double minExtent;

  /// 展开态日历内容（裸日历，不含卡片壳 —— 壳由本 delegate 按可见高度现拼）。
  final Widget calendar;

  /// 同一份展开态日历，但不画底部那颗把手。滚动一开始就换上它：
  /// 箭头在卡片最底下，收缩时只会被裁成半颗，不如直接消失（用户 2026-12-03 要求
  /// 「由展开到慢慢收缩的过程中箭头先隐藏」）。
  final Widget calendarNoToggle;

  /// 收起态日历（只剩年月标题 + 右侧箭头）。收到 [_calendarCollapsedExtent] 时使用，
  /// 保证钉住之后的样子和手动收起逐像素一致；收起后能再点开也全靠它身上那颗箭头。
  final Widget Function() collapsedCalendar;

  /// 卡片背后的页面底色：置顶区整块铺这个色，缝里不会漏出下面的回忆卡 / 列表。
  final Color background;

  /// 卡片自己的底色：底部渐隐带渐到它。
  final Color cardColor;

  /// 把当前可见高度回报给页面：月份联动要拿日历下边缘当参照线。
  final ValueChanged<double> onExtent;

  /// 收起态日历只建一次：滚动过程中每帧都要重新排版，别每帧都重建一棵日历。
  Widget? _collapsed;

  /// 上下外侧留白 + 卡片内边距，和 [_calendarExpandedExtent] / 收起态对齐。
  static const double _outerTop = 8;
  static const double _outerBottom = 8;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final extent = (maxExtent - shrinkOffset).clamp(minExtent, maxExtent);
    onExtent(extent);

    // 「收了多深」只按可见高度算，不按 max/minExtent 的差算：
    // 手动收起时高度动画会把 maxExtent 一路压到 68，和 minExtent 相等（span == 0），
    // 用 span 反推的话进度恒为 0、也永远判不出「已收起」—— 结果就是手动收起后
    // 换不上带箭头的那份，卡在收起高度却点不开
    // （用户 2026-12-03 报的「打开页面直接点收起之后无法展开」）。
    final progress =
        ((_calendarExpandedExtent - extent) /
                (_calendarExpandedExtent - _calendarCollapsedExtent))
            .clamp(0.0, 1.0);
    // 「收起态」只认高度：68 就换那份带箭头的收起卡。别按「有没有被钉住」判 ——
    // 手动收起的动画期间高度已经到 68，用展开版的排版去裁会把年月标题切掉半行。
    final fullyCollapsed = extent <= _calendarCollapsedExtent + 0.5;

    // 卡片内上下留白随收缩进度**连续**过渡（12/14 → 8/8）。
    // 以前这里是 `fullyCollapsed ? 8 : 12` 的硬跳：收到 68.5 那一刻换成收起态，
    // 标题会往上弹 4dp，看着就是「快要收起和完全收起时文字轻微位移」
    // （用户 2026-12-03 报的）。改成跟 progress 一起线性走：展开态仍是 12/14，
    // 收到底仍是 8/8，两个端点一个像素都不变，中间不再有台阶。
    final padTop = 12.0 - 4.0 * progress;
    final padBottom = 14.0 - 6.0 * progress;
    final cardHeight = (extent - _outerTop - _outerBottom).clamp(0.0, 1e5);
    final innerHeight = (cardHeight - padTop - padBottom).clamp(0.0, 1e5);
    // 渐隐从刚开始收缩就淡入，到 30% 就到位：切得越深，越需要盖住断口。
    // 高度跟着「标题行以下还剩多少」走 —— 收到最矮时只剩十来像素，别把标题一起淡掉。
    final fade = fullyCollapsed ? 0.0 : (progress / 0.3).clamp(0.0, 1.0);
    final fadeSpan = fullyCollapsed
        ? 0.0
        : (innerHeight - _calendarTitleRow).clamp(0.0, _calendarFadeHeight);
    // 正在被滚动 / 收起动画压矮：先把把手藏掉，别让它被裁成半颗。
    final shrinking =
        progress > 0.001 || maxExtent < _calendarExpandedExtent - 0.5;
    final content = fullyCollapsed
        ? (_collapsed ??= collapsedCalendar())
        : (shrinking ? calendarNoToggle : calendar);

    return SizedBox(
      height: extent,
      width: double.infinity,
      child: Stack(
        children: [
          // 整块置顶区铺一层页面底色：左右 16 / 上 8 的留白也盖住，
          // 回忆卡 / 日记列表从下面滚过去时不会从缝里漏出来。
          Positioned.fill(child: ColoredBox(color: background)),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                16,
                _outerTop,
                16,
                _outerBottom,
              ),
              // 卡片高度 = 可见高度：下圆角永远在可见边缘上，不会被直线切平。
              child: SizedBox(
                height: cardHeight,
                child: TonalCard(
                  padding: EdgeInsets.fromLTRB(14, padTop, 14, padBottom),
                  child: Stack(
                    children: [
                      // 内容按自然高度排，多出来的由卡片自己的圆角裁切。
                      Positioned.fill(
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.topCenter,
                            minHeight: 0,
                            // 不限制内容高度：让它按自然高度排（字号放大也不会
                            // 撞出溢出条），多余部分交给上面这层 ClipRect。
                            maxHeight: double.infinity,
                            child: content,
                          ),
                        ),
                      ),
                      if (fade > 0 && fadeSpan > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: fadeSpan,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: fade,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      cardColor.withValues(alpha: 0),
                                      cardColor,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 收缩途中不画任何箭头（用户 2026-12-03 要求「慢慢收缩过程中箭头先隐藏」）。
          // 收到底之后由收起态那份自带的箭头接管，位置和这颗完全一致。
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _CalendarHeaderDelegate oldDelegate) {
    return oldDelegate.maxExtent != maxExtent ||
        oldDelegate.minExtent != minExtent ||
        oldDelegate.calendar != calendar ||
        oldDelegate.calendarNoToggle != calendarNoToggle ||
        oldDelegate.background != background ||
        oldDelegate.cardColor != cardColor;
  }
}

/// 整月日历：`expanded` 为 false 时只剩一行年月标题 + 右侧箭头。
class _FullMonthCalendar extends StatelessWidget {
  const _FullMonthCalendar({
    required this.month,
    required this.diaryDates,
    required this.selectedDate,
    required this.expanded,
    this.showToggle = true,
    required this.onToggleExpanded,
    required this.onOpenFilter,
    required this.onDateSelected,
  });

  final DateTime month;
  final Set<String> diaryDates;
  final String selectedDate;

  /// 是否展开整月；false 时只露「年月 + 箭头」这一行。
  final bool expanded;

  /// 是否画底部的展开 / 收起把手。横屏强制展开，把手没用还白占 24dp。
  final bool showToggle;
  final VoidCallback onToggleExpanded;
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
    // 一个月可能是 4 / 5 / 6 行。整张卡片不跟着月份跳高跳低，一律按 6 行
    // 总高排版：行数少的月份下方留空。会话 AY：行高 34 → 28（6 行 204 → 168），
    // 给下面的日记列表多腾 36dp；日格数字仍是 24×24，跟着行高居中不裁切。
    const rowHeight = 28.0;
    const gridHeight = rowHeight * 6;

    final weekdayHeader = Row(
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
    );

    // 会话 CV：收起态的箭头不再单独占一行，而是浮在卡片右上角、和年月标题同一
    // 行，收起时整张卡片矮 26dp；展开时用 AnimatedAlign 滑到网格下方居中，回到
    // 原来的位置。两种状态之间箭头有 200ms 的位置过渡，不是突然跳过去。
    final toggle = !showToggle
        ? null
        : SizedBox(
            width: 40,
            height: 26,
            child: Material(
              type: MaterialType.transparency,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onToggleExpanded,
                child: Center(
                  child: Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 年月标题居中放在日历正上方（会话 CV：原来靠左），字号提到
            // titleMedium；箭头浮在右上角，不吃行高。
            Align(
              alignment: Alignment.center,
              child: InkWell(
                onTap: onOpenFilter,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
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
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              // 会话 AY：收起时整个网格（星期行 + 日期）都不构建，只留年月标题
              // 和箭头；不再像之前那样还露一周。
              // 会话 CV：展开时网格下方留 26dp 给「底部居中」的箭头，收起时这
              // 块空白跟着一起被 AnimatedSize 收掉。
              child: expanded
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 2),
                        weekdayHeader,
                        const SizedBox(height: 2),
                        // 固定 6 行的高度，实际行数不足时下方留空（行距不动）。
                        SizedBox(
                          height: gridHeight,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var row = 0; row < rows; row++)
                                _weekRow(
                                  context,
                                  row,
                                  leading,
                                  daysInMonth,
                                  today,
                                  rowHeight,
                                ),
                              const Spacer(),
                            ],
                          ),
                        ),
                        if (showToggle) const SizedBox(height: 26),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        // 箭头叠在整块日历之上，用对齐方式表达位置：收起 = 右上角，
        // 展开 = 网格下方居中。AnimatedAlign 负责两者之间的位移。
        if (toggle != null)
          Positioned.fill(
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              // 收起时 Stack 只有标题那一行高，centerRight 正好把 26dp 的箭头
              // 在行内垂直居中；展开时降到底部居中。
              alignment: expanded
                  ? Alignment.bottomCenter
                  : Alignment.centerRight,
              child: toggle,
            ),
          ),
      ],
    );
  }

  /// 一周 7 格。offset 超出本月时由 [_dayCell] 补成上 / 下个月的灰字。
  Widget _weekRow(
    BuildContext context,
    int week,
    int leading,
    int daysInMonth,
    String today,
    double rowHeight,
  ) {
    return Row(
      children: [
        for (var col = 0; col < 7; col++)
          Expanded(
            child: _dayCell(
              context,
              week * 7 + col - leading + 1,
              daysInMonth,
              today,
              rowHeight,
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 超出本月的格子不清空：DateTime 会自动进退到上 / 下个月，
    // 把那些日期用灰字画出来，这一行/一整周看起来就是连续的七天。
    final date = DateTime(month.year, month.month, day);
    if (day < 1 || day > daysInMonth) {
      return SizedBox(
        height: rowHeight,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Center(
                child: Text(
                  '${date.day}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.38),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 1),
            const SizedBox(width: 3, height: 3),
          ],
        ),
      );
    }
    final ymd = formatYmd(date);
    final hasDiary = diaryDates.contains(ymd);
    final isToday = today == ymd;
    final selected = selectedDate == ymd;
    // 日格数字再白一点：这套深色主题的 onSurface / onSurfaceVariant 都偏灰绿，
    // 往白色提一档，层次（普通 / 今天·选中）不变。浅色主题不动，免得白字看不见。
    Color brighten(Color base) => theme.brightness == Brightness.dark
        ? (Color.lerp(base, Colors.white, 0.35) ?? base)
        : base;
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
                            : brighten(
                                isToday || selected
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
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
      // 左边不留 4：卡片本身就在列表的 16 内边距里，标签要跟卡片左沿对齐。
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
