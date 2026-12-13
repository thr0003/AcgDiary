import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_sort.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/settings/sync_conflict_dialog.dart';
import 'package:acg_diary/pages/settings/sync_result_dialog.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';
import 'package:acg_diary/utils/kf_date.dart';
import 'package:acg_diary/utils/page_memory.dart';
import 'package:acg_diary/utils/theme.dart';

class AnimePage extends StatefulWidget {
  const AnimePage({super.key});

  @override
  State<AnimePage> createState() => _AnimePageState();
}

class _AnimePageState extends State<AnimePage> {
  AnimeStatus? _status = AnimeStatus.watching;
  late AnimeSort _sort = _readSort();
  late bool _ascending = GStorage.getSetting(AppSettings.animeSortAscending);
  late AnimeView _view = AnimeView.fromName(
    GStorage.getSetting(AppSettings.animeView),
  );
  late bool _showCover = GStorage.getSetting(AppSettings.animeDetailShowCover);

  /// 详细信息表显示哪些列（标题列固定显示，不在里面）。存设置，跨启动保留。
  late final Set<_DetailCol> _detailCols = _initialDetailCols();
  final TextEditingController _search = TextEditingController();

  /// 没存过设置时用老样子：放送 / 开始看 / 看完，评分列默认关。
  static Set<_DetailCol> _initialDetailCols() {
    final raw = GStorage.getSetting(AppSettings.animeDetailColumns);
    if (raw.isEmpty) {
      return {_DetailCol.quarter, _DetailCol.start, _DetailCol.finish};
    }
    final saved = raw.split(',');
    return {
      for (final col in _DetailCol.values)
        if (saved.contains(col.name)) col,
    };
  }

  /// 可见列按枚举顺序排，跟菜单里的顺序一致。
  List<_DetailCol> get _visibleDetailCols => [
    for (final col in _DetailCol.values)
      if (_detailCols.contains(col)) col,
  ];

  void _toggleDetailCol(_DetailCol col) {
    setState(() {
      if (!_detailCols.remove(col)) _detailCols.add(col);
    });
    GStorage.putSetting(
      AppSettings.animeDetailColumns,
      _detailCols.map((col) => col.name).join(','),
    );
  }

  /// 三种视图各一个滚动控制器：位置互不干扰，也方便分别记进 [PageMemory]。
  final ScrollController _gridScroll = ScrollController();
  final ScrollController _listScroll = ScrollController();
  final ScrollController _detailScroll = ScrollController();

  /// 当前状态页签在 [PageMemory] 里的键。切走再回来连页签一起复原，
  /// 否则「上次翻到哪」会落到另一个分类的列表上，位置就没有意义了。
  static const String _statusMemoryKey = 'anime.status';
  final Set<String> _tagFilter = {};
  bool _tagFilterAll = false;
  bool _syncing = false;

  static AnimeSort _readSort() {
    final name = GStorage.getSetting(AppSettings.animeSort);
    for (final sort in AnimeSort.values) {
      if (sort.name == name) return sort;
    }
    return AnimeSort.recentlyModified;
  }

  @override
  void initState() {
    super.initState();
    _status = _restoreStatus();
    _gridScroll.addListener(() => _rememberOffset(AnimeView.grid, _gridScroll));
    _listScroll.addListener(() => _rememberOffset(AnimeView.list, _listScroll));
    _detailScroll.addListener(
      () => _rememberOffset(AnimeView.detail, _detailScroll),
    );
    LibraryStore.instance.addListener(_onChanged);
    _restoreScrollOffset();
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onChanged);
    _search.dispose();
    _gridScroll.dispose();
    _listScroll.dispose();
    _detailScroll.dispose();
    super.dispose();
  }

  AnimeStatus? _restoreStatus() {
    final name = PageMemory.read<String>(_statusMemoryKey);
    if (name == null) return AnimeStatus.watching;
    if (name == 'all') return null;
    for (final status in AnimeStatus.values) {
      if (status.name == name) return status;
    }
    return AnimeStatus.watching;
  }

  /// 当前视图正在用的滚动控制器。
  ScrollController get _activeScroll => switch (_view) {
    AnimeView.grid => _gridScroll,
    AnimeView.list => _listScroll,
    AnimeView.detail => _detailScroll,
  };

  /// 位置按「视图 + 状态页签」分开记：换了分类就该从头看，不该继承旧偏移。
  String _offsetKey(AnimeView view) =>
      'anime.${view.name}.${_status?.name ?? 'all'}';

  /// 随时记位置（不能等 dispose：那时控制器已经 detach，取不到 offset）。
  void _rememberOffset(AnimeView view, ScrollController controller) {
    if (!controller.hasClients) return;
    PageMemory.writeOffset(_offsetKey(view), controller.offset);
  }

  void _restoreScrollOffset() {
    final saved = PageMemory.readOffset(_offsetKey(_view));
    if (saved == null) return;
    var attempts = 0;

    void restore() {
      if (!mounted) return;
      final controller = _activeScroll;
      if (!controller.hasClients ||
          controller.position.maxScrollExtent <= 0) {
        if (attempts++ < 3) {
          WidgetsBinding.instance.addPostFrameCallback((_) => restore());
        }
        return;
      }
      controller.jumpTo(
        saved.clamp(0.0, controller.position.maxScrollExtent),
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => restore());
  }

  /// 换分类 / 换排序 / 改搜索词之后不该还停在中段，直接回顶。
  void _resetScroll() {
    final controller = _activeScroll;
    if (controller.hasClients) controller.jumpTo(0);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  List<AnimeEntry> get _entries => LibraryStore.instance.queryAnime(
    status: _status,
    keyword: _search.text,
    sort: _sort,
    ascending: _ascending,
    personalTags: _tagFilter,
    matchAllPersonalTags: _tagFilterAll,
  );

  Future<void> _setStatus(AnimeStatus? status) async {
    if (status == _status) return;
    setState(() => _status = status);
    PageMemory.write(_statusMemoryKey, status?.name ?? 'all');
    _resetScroll();
  }

  Future<void> _setSort(AnimeSort sort) async {
    if (sort == _sort) return;
    setState(() => _sort = sort);
    _resetScroll();
    await GStorage.putSetting(AppSettings.animeSort, sort.name);
  }

  Future<void> _toggleDirection() async {
    setState(() => _ascending = !_ascending);
    _resetScroll();
    await GStorage.putSetting(AppSettings.animeSortAscending, _ascending);
  }

  Future<void> _setView(AnimeView view) async {
    if (view == _view) return;
    setState(() => _view = view);
    // 换视图后是新控制器，等它挂上视口再回顶。
    WidgetsBinding.instance.addPostFrameCallback((_) => _resetScroll());
    await GStorage.putSetting(AppSettings.animeView, view.name);
  }

  Future<void> _openDetail(AnimeEntry entry) async {
    await context.pushNamed(
      '/animeDetail/',
      arguments: AnimeDetailArgs(key: entry.key),
    );
    if (mounted) setState(() {});
  }

  /// 右下角加号：与侧栏「搜索番剧」完全一致，直接进完整搜索页。
  ///
  /// 不再弹「搜索番剧 / 本地图片」选番窗（本地图片建档入口已按需求去掉）；
  /// 在搜索结果里点条目进 Bangumi 详情页，用「添加」选状态后才写入数据库。
  void _addAnime() {
    context.pushNamed('/search/');
  }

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
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = _entries;

    return Scaffold(
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 72,
        title: Text(
          '数据库',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          // 和日记页统一成纯图标（2026-12-05 用户要求）：
          // 两个页面的同步入口都是 24 号 sync 图标，跑的时候换成 16 的转圈。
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
        onPressed: _addAnime,
        tooltip: '添加番剧',
        shape: const CircleBorder(),
        child: const Icon(Icons.add),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            _StatusTabs(selected: _status, onSelected: _setStatus),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 窗口窄的时候搜索框跟着缩，避免整行溢出。
                  final narrow = constraints.maxWidth < 860;
                  final searchWidth = narrow ? 150.0 : 260.0;
                  return Row(
                    children: [
                      // 搜索框固定宽度，右侧留白给排序控件，不再占满整行。
                      SizedBox(
                        width: searchWidth,
                        child: TextField(
                          controller: _search,
                          onChanged: (_) {
                            _resetScroll();
                            setState(() {});
                          },
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '搜索数据库',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close, size: 16),
                                    onPressed: () {
                                      _search.clear();
                                      setState(() {});
                                    },
                                  ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      _TagFilterButton(
                        usage: LibraryStore.instance.personalTagUsage,
                        selected: _tagFilter,
                        matchAll: _tagFilterAll,
                        compact: narrow,
                        onToggle: (tag) {
                          _resetScroll();
                          setState(() {
                            if (!_tagFilter.remove(tag)) _tagFilter.add(tag);
                          });
                        },
                        onMatchAllChanged: (value) {
                          _resetScroll();
                          setState(() => _tagFilterAll = value);
                        },
                        onClear: () {
                          _resetScroll();
                          setState(_tagFilter.clear);
                        },
                      ),
                      const SizedBox(width: 8),
                      _DirectionPill(
                        ascending: _ascending,
                        onPressed: _toggleDirection,
                      ),
                      const SizedBox(width: 8),
                      _SortPill(value: _sort, onChanged: _setSort),
                      const SizedBox(width: 8),
                      _ViewPill(value: _view, onChanged: _setView),
                    ],
                  );
                },
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? _emptyState(context)
                  : switch (_view) {
                      AnimeView.grid => _CoverWall(
                        entries: entries,
                        controller: _gridScroll,
                        onTap: _openDetail,
                      ),
                      AnimeView.list => _AnimeList(
                        entries: entries,
                        controller: _listScroll,
                        onTap: _openDetail,
                      ),
                      AnimeView.detail => _DetailTable(
                        entries: entries,
                        controller: _detailScroll,
                        showCover: _showCover,
                        onToggleCover: () async {
                          setState(() => _showCover = !_showCover);
                          await GStorage.putSetting(
                            AppSettings.animeDetailShowCover,
                            _showCover,
                          );
                        },
                        columns: _visibleDetailCols,
                        onToggleColumn: _toggleDetailCol,
                        onTap: _openDetail,
                      ),
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    final filtering =
        _search.text.trim().isNotEmpty || _tagFilter.isNotEmpty;
    return GeneralEmptyState(
      icon: filtering ? Icons.search_off : Icons.video_library_outlined,
      title: filtering
          ? '没有匹配的番剧'
          : _status == null
          ? '资料库还是空的'
          : '「${_status!.label}」里还没有番剧',
      actions: const [Text('从左上角的搜索入口添加番剧')],
    );
  }
}

class _StatusTabs extends StatelessWidget {
  const _StatusTabs({required this.selected, required this.onSelected});

  final AnimeStatus? selected;
  final ValueChanged<AnimeStatus?> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = <(AnimeStatus?, String, int)>[
      for (final status in AnimeStatus.tabOrder)
        (status, status.label, LibraryStore.instance.countOf(status)),
      (null, '全部', LibraryStore.instance.allAnime.length),
    ];
    final current = items.firstWhere((item) => item.$1 == selected);
    return SizedBox(
      height: 46,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            // 窄窗口下这一排自己横向滚动，右侧统计始终钉在最右边。
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      _StatusTabChip(
                        label: items[i].$2,
                        selected: selected == items[i].$1,
                        onTap: () => onSelected(items[i].$1),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '共 ${current.$3} 部',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 状态筛选：圆角矩形胶囊，选中态底色与文字色渐变（200ms），水波压到极淡。
class _StatusTabChip extends StatelessWidget {
  const _StatusTabChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = selected
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    return Material(
      color: selected ? colors.primaryContainer : colors.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      animationDuration: const Duration(milliseconds: 200),
      child: InkWell(
        onTap: onTap,
        splashColor: foreground.withValues(
          alpha: ClickFeedback.splashOnTintedAlpha,
        ),
        highlightColor: foreground.withValues(
          alpha: ClickFeedback.highlightOnTintedAlpha,
        ),
        hoverColor: foreground.withValues(
          alpha: ClickFeedback.hoverOnTintedAlpha,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: foreground,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具栏胶囊外壳（标签筛选 / 升序 / 排序 / 视图共用）：
/// 底色与描边交给 Material，水波、悬停高亮都由 Material 裁到同一颗圆角里。
/// 不要把 decoration 再放进 InkWell 内部——那样底色会盖住水波，圆角也裁不到。
class _ToolPill extends StatelessWidget {
  const _ToolPill({required this.child, this.onTap, this.active = false});

  final Widget child;
  final VoidCallback? onTap;
  final bool active;

  static const double radius = 12;
  static const double height = 38;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = active ? colors.primary : colors.onSurfaceVariant;
    return Material(
      color: active
          ? colors.primaryContainer.withValues(alpha: 0.35)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: active ? colors.primary : colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      animationDuration: const Duration(milliseconds: 200),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        splashColor: foreground.withValues(
          alpha: ClickFeedback.splashAlpha,
        ),
        highlightColor: foreground.withValues(
          alpha: ClickFeedback.highlightAlpha,
        ),
        hoverColor: foreground.withValues(
          alpha: ClickFeedback.hoverAlpha,
        ),
        // 高度锁 38（与状态 tab 一致），宽度按内容；整块都是热区。
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Center(widthFactor: 1, child: child),
          ),
        ),
      ),
    );
  }
}

class _TagFilterButton extends StatelessWidget {
  const _TagFilterButton({
    required this.usage,
    required this.selected,
    required this.matchAll,
    required this.onToggle,
    required this.onMatchAllChanged,
    required this.onClear,
    required this.compact,
  });

  final List<({String tag, int count})> usage;
  final Set<String> selected;
  final bool matchAll;
  final ValueChanged<String> onToggle;
  final ValueChanged<bool> onMatchAllChanged;
  final VoidCallback onClear;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = selected.isNotEmpty;
    return MenuAnchor(
      // 与全站菜单同一套：面板顶边落在按钮底边下方 4（bottomStart）。
      // 下方空间不足时 MenuAnchor 会自己翻到按钮上方，不用额外处理。
      style: const MenuStyle(alignment: AlignmentDirectional.bottomStart),
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        SizedBox(
          width: 280,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '匹配方式',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    _MatchChip(
                      label: '任一',
                      selected: !matchAll,
                      onTap: () => onMatchAllChanged(false),
                    ),
                    const SizedBox(width: 6),
                    _MatchChip(
                      label: '全部',
                      selected: matchAll,
                      onTap: () => onMatchAllChanged(true),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (usage.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '还没有用过标签',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300),
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          for (final item in usage)
                            InkWell(
                              onTap: () => onToggle(item.tag),
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 4,
                                ),
                                child: Row(
                                  children: [
                                    IgnorePointer(
                                      child: SizedBox(
                                        width: 26,
                                        height: 26,
                                        child: Checkbox(
                                          value: selected.contains(item.tag),
                                          onChanged: (_) {},
                                          visualDensity: VisualDensity.compact,
                                          materialTapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        item.tag,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${item.count}',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (selected.isNotEmpty) ...[
                  const Divider(height: 16),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: onClear,
                      child: const Text('清除'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
      builder: (context, controller, child) {
        return _ToolPill(
          active: active,
          onTap: () => controller.isOpen ? controller.close() : controller.open(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.label_outline,
                size: 16,
                color: active ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              if (compact)
                if (active)
                  Text(
                    '${selected.length}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                    ),
                  )
                else
                  const SizedBox.shrink()
              else
                Text(
                  active ? '标签 ${selected.length}' : '标签筛选',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: active ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
              Icon(
                Icons.arrow_drop_down,
                size: 18,
                color: active ? colors.primary : colors.onSurfaceVariant,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MatchChip extends StatelessWidget {
  const _MatchChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: selected ? colors.primaryContainer : Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: selected
                  ? colors.onPrimaryContainer
                  : colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _SortPill extends StatelessWidget {
  const _SortPill({required this.value, required this.onChanged});

  final AnimeSort value;
  final ValueChanged<AnimeSort> onChanged;

  @override
  Widget build(BuildContext context) {
    return _MenuPill<AnimeSort>(
      label: value.label,
      selected: value,
      values: AnimeSort.values,
      labelOf: (item) => item.label,
      onChanged: onChanged,
      icon: Icons.sort_rounded,
    );
  }
}

/// 升序 / 降序切换：对所有排序方式统一生效。
class _DirectionPill extends StatelessWidget {
  const _DirectionPill({required this.ascending, required this.onPressed});

  final bool ascending;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Tooltip(
      message: ascending ? '当前升序，点击改为降序' : '当前降序，点击改为升序',
      child: _ToolPill(
        onTap: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              ascending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              ascending ? '升序' : '降序',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewPill extends StatelessWidget {
  const _ViewPill({required this.value, required this.onChanged});

  final AnimeView value;
  final ValueChanged<AnimeView> onChanged;

  @override
  Widget build(BuildContext context) {
    return _MenuPill<AnimeView>(
      label: value.label,
      selected: value,
      values: AnimeView.values,
      labelOf: (item) => item.label,
      onChanged: onChanged,
      icon: switch (value) {
        AnimeView.grid => Icons.grid_view_rounded,
        AnimeView.list => Icons.view_module_rounded,
        AnimeView.detail => Icons.table_rows_rounded,
      },
    );
  }
}

/// 带选中圆点的单选菜单。
class _MenuPill<T> extends StatelessWidget {
  const _MenuPill({
    required this.label,
    required this.selected,
    required this.values,
    required this.labelOf,
    required this.onChanged,
    required this.icon,
  });

  final String label;
  final T selected;
  final List<T> values;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MenuAnchor(
      // 与全站菜单同一套：面板顶边落在按钮底边下方 4（bottomStart）。
      // 下方空间不足时 MenuAnchor 会自己翻到按钮上方，不用额外处理。
      style: const MenuStyle(alignment: AlignmentDirectional.bottomStart),
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        for (final value in values)
          MenuItemButton(
            onPressed: () => onChanged(value),
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(144, 42)),
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 16),
              ),
              alignment: AlignmentDirectional.centerStart,
            ),
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: value == selected
                        ? colors.primary
                        : Colors.transparent,
                  ),
                ),
                const SizedBox(width: 10),
                Text(labelOf(value)),
              ],
            ),
          ),
      ],
      builder: (context, controller, child) => Tooltip(
        message: label,
        child: _ToolPill(
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: colors.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              Icon(
                Icons.arrow_drop_down,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _cover(AnimeEntry entry, {BoxFit fit = BoxFit.cover}) {
  return EntryCover(url: entry.coverSource, fit: fit);
}

class _CoverWall extends StatelessWidget {
  const _CoverWall({
    required this.entries,
    required this.controller,
    required this.onTap,
  });

  final List<AnimeEntry> entries;
  final ScrollController controller;
  final ValueChanged<AnimeEntry> onTap;

  /// 封面固定按 158 × 245 的比例（≈0.645）在当前格宽下等比缩放。
  static const double _coverRatio = 245 / 158;

  /// 封面下方：间距 6 + 两行标题 31 + 底部余量 10。
  static const double _textBlock = 47;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        const padding = EdgeInsets.fromLTRB(16, 8, 16, 96);
        const crossSpacing = 12.0;
        final columns = (constraints.maxWidth / 168).floor().clamp(2, 8);
        final usable = constraints.maxWidth - padding.horizontal;
        final cellWidth = (usable - crossSpacing * (columns - 1)) / columns;
        final coverHeight = cellWidth * _coverRatio;
        return GridView.builder(
          controller: controller,
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 14,
            crossAxisSpacing: crossSpacing,
            mainAxisExtent: coverHeight + _textBlock,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => onTap(entry),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      height: coverHeight,
                      width: double.infinity,
                      child: _cover(entry),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      entry.displayTitle,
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
          },
        );
      },
    );
  }
}

/// 卡片视图：左侧封面 + 右侧标题（最多三行）。
///
/// 卡片固定 2:1（宽:高），高度由列宽算，窗口变宽只会加列、不会把卡片拉变形。
/// 手机竖屏固定两列；电脑与手机横屏按可用宽度算列数（最小卡宽 200、缝 10）。
class _AnimeList extends StatelessWidget {
  const _AnimeList({
    required this.entries,
    required this.controller,
    required this.onTap,
  });

  final List<AnimeEntry> entries;
  final ScrollController controller;
  final ValueChanged<AnimeEntry> onTap;

  static const double _gap = 10;
  static const double _minCardWidth = 200;
  static const double _pagePadding = 16;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final avail = constraints.maxWidth - _pagePadding * 2;
        // 与安卓端同一套规则（round 而不是 floor），保证两端 / 数据库与年鉴
        // 的列数在同样可用宽下一致。桌面端的 round 在部分宽度会比原来多一列、
        // 卡片略窄（如可用宽 895–1000 时 4 列 → 5 列），换来「卡宽恒定 150–220」。
        final columns = ((avail + _gap) / (_minCardWidth + _gap))
            .round()
            .clamp(2, 12);
        final cardWidth = (avail - _gap * (columns - 1)) / columns;
        return GridView.builder(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(
            _pagePadding,
            8,
            _pagePadding,
            96,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: _gap,
            crossAxisSpacing: _gap,
            mainAxisExtent: cardWidth / 2,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) => _AnimeListTile(
            entry: entries[index],
            onTap: () => onTap(entries[index]),
          ),
        );
      },
    );
  }
}

class _AnimeListTile extends StatelessWidget {
  const _AnimeListTile({required this.entry, required this.onTap});

  final AnimeEntry entry;
  final VoidCallback onTap;

  static const double _titleFontSize = 13.5;
  static const double _titleHeight = 1.3;
  static const double _titleLineBox = _titleFontSize * _titleHeight;

  /// 封面宽 = 高 × 该系数（原 2/3 ≈ 0.667，现在 0.72）。
  /// 2026-12-03 用户第二次要「图片再大一点」：同一高度下再宽 8%。
  static const double _coverWidthFactor = 0.72;

  static const double _coverInset = 4;
  static const double _coverInsetTotal = _coverInset * 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // 上下各留 4（8 → 6 → 4）：留白一收，封面跟着变大；
            // 宽度按 _coverWidthFactor 一起长（用户 2026-12-03「图片还可以再大一点」）。
            final coverHeight = (constraints.maxHeight - _coverInsetTotal).clamp(
              0.0,
              double.infinity,
            );
            // 窗口再窄也不让三行字撑破卡片。
            final titleLines = (coverHeight / _titleLineBox).floor().clamp(1, 3);
            return Padding(
              padding: const EdgeInsets.all(_coverInset),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: coverHeight * _coverWidthFactor,
                      child: _cover(entry),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    // 标题顶部对齐：所有卡片的第一行都贴在同一个高度上，
                    // 不随行数上下浮动；再用 4dp 上内边距整体往下挪一点，
                    // 别贴着卡片上沿（用户 2026-12-03：「卡片内字整体下移一点」）。
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          entry.displayTitle,
                          maxLines: titleLines,
                          overflow: TextOverflow.ellipsis,
                          // 每行行高锁死：中英混排时字形不同会让行高跳动。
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

/// 空值只显示一个破折号。破折号只有一个字宽，贴着列左边缘会显得比上方的
/// 列标题偏左，所以按列标题的字数补一点左距，让它落在标题文字的中心下方：
/// 标题 n 个字、破折号 1 个字，两边各让 (n-1)/2 个字宽。汉字按 labelSmall
/// 的字号 11dp 估算，破折号自身也接近一字宽。
double _dashInset(String text, String columnTitle) =>
    text.trim() == '—' ? (columnTitle.length - 1) * 5.5 : 0;

/// 详细信息表里可开关的列。标题列固定显示，不在菜单里。
///
/// [minWidth] 是最小宽度（日期列按最长文本「2025.12.19」约 54.4 留余量），
/// [weight] 是空间富余时的比例份数，标题列固定算 4 份。
enum _DetailCol {
  quarter('放送', 66, 2),
  start('开始看', 56, 2),
  finish('看完', 56, 2),
  score('评分', 46, 1.2);

  const _DetailCol(this.label, this.minWidth, this.weight);

  final String label;
  final double minWidth;
  final double weight;
}

/// 详细信息表的列间距与左右留白。
const double _detailColGap = 10;
const double _detailRowPadLeft = 16;
const double _detailRowPadRight = 16;

/// 表头右上角「列开关」按钮的点击区。它**悬浮**在表头上、不参与 Row 布局，
/// 所以不占任何列宽 —— 各列宽度和没这个按钮时完全一样。
/// 取 24（不是 28）：图标 16 居中后落在最后一列标签右侧的空白里，
/// 万一列被压到硬下限也不会盖住标签文字。
const double _detailMenuSlot = 24;

/// 标题列被挤时的底线。低于这宽度标题就只剩省略号了，不如让后面几列
/// 各自收一点（见 [_DetailColumns.of] 的压缩分支）。
const double _detailTitleFloor = 44;

/// 算好的列宽。表头标题列比数据行宽出封面那 56：表头没有封面占位，
/// 靠这 56 抵消下方封面，后面几列的起点才能和数据行对齐。
class _DetailColumns {
  const _DetailColumns({
    required this.headTitle,
    required this.rowTitle,
    required this.widths,
  });

  final double headTitle;
  final double rowTitle;

  /// 可见列 → 宽度，只含 [cols] 里传进来的列。
  final Map<_DetailCol, double> widths;

  static _DetailColumns of(
    double maxWidth, {
    required bool showCover,
    required List<_DetailCol> cols,
  }) {
    const cover = 56.0; // 封面 44 + 右侧 12
    // 这里**不**为表头那个列开关按钮扣宽度：按钮是悬浮在表头右上角的，
    // 不参与 Row 布局，列宽与没有它时一致。
    final rowInner =
        maxWidth -
        _detailRowPadLeft -
        _detailRowPadRight -
        (showCover ? cover : 0);
    final avail = rowInner - _detailColGap * cols.length;
    if (avail <= 0 || cols.isEmpty) {
      return _DetailColumns(
        headTitle: avail > 0 ? avail : 0,
        rowTitle: avail > 0 ? avail : 0,
        widths: {for (final col in cols) col: 0},
      );
    }
    // 标题 4 份 + 各列按 weight 分剩下的。
    final unit = avail / (4 + cols.fold<double>(0, (s, c) => s + c.weight));
    final desired = <_DetailCol, double>{};
    var sumDesired = 0.0;
    for (final col in cols) {
      final raw = unit * col.weight;
      desired[col] = raw > col.minWidth ? raw : col.minWidth;
      sumDesired += desired[col]!;
    }
    final widths = Map<_DetailCol, double>.of(desired);
    var title = avail - sumDesired;
    if (title < _detailTitleFloor) {
      // 列吃得太狠（多开了评分列、又窄屏）：各列从理想宽往「硬下限」
      // （最小宽 × 0.85）压，压到正好把标题托到底线为止，两边都不溢出。
      final budget = avail - _detailTitleFloor;
      final hard = <_DetailCol, double>{};
      var sumHard = 0.0;
      for (final col in cols) {
        hard[col] = col.minWidth * 0.85;
        sumHard += hard[col]!;
      }
      if (budget <= 0) {
        for (final col in cols) {
          widths[col] = 0;
        }
      } else if (sumHard >= budget) {
        final k = budget / sumHard;
        for (final col in cols) {
          widths[col] = hard[col]! * k;
        }
      } else {
        final k = (budget - sumHard) / (sumDesired - sumHard);
        for (final col in cols) {
          widths[col] = hard[col]! + (desired[col]! - hard[col]!) * k;
        }
      }
      title = budget > 0 ? _detailTitleFloor : avail;
    }
    return _DetailColumns(
      headTitle: title + (showCover ? cover : 0),
      rowTitle: title,
      widths: widths,
    );
  }
}

class _DetailTable extends StatelessWidget {
  const _DetailTable({
    required this.entries,
    required this.controller,
    required this.showCover,
    required this.onToggleCover,
    required this.columns,
    required this.onToggleColumn,
    required this.onTap,
  });

  final List<AnimeEntry> entries;
  final ScrollController controller;
  final bool showCover;
  final VoidCallback onToggleCover;

  /// 当前可见的列，已按 [_DetailCol] 的声明顺序排好。
  final List<_DetailCol> columns;
  final ValueChanged<_DetailCol> onToggleColumn;
  final ValueChanged<AnimeEntry> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _DetailColumns.of(
          constraints.maxWidth,
          showCover: showCover,
          cols: columns,
        );
        return Column(
          children: [
            // 表头放在滚动区外面：列表往下滑时这一行一直置顶。
            // 整行 42 高（2026-12-05 用户要求 360×42；原 6 + 40 + 4 = 50）：
            // 内容 36、上下各留 3，间距对称。
            Padding(
              padding: const EdgeInsets.fromLTRB(
                _detailRowPadLeft,
                3,
                _detailRowPadRight,
                3,
              ),
              child: SizedBox(
                height: 36,
                // 表头文字占满整行，列开关按钮叠在右上角：按钮不参与 Row 布局，
                // 所以不会从「标题 / 放送 / …」那里抢走任何宽度。
                child: Stack(
                  children: [
                    // fill 让 Row 撑满 36 高，行内文字才会和右边按钮一样垂直居中。
                    Positioned.fill(
                      child: Row(
                        children: [
                          // 标题与眼睛永远贴在行首：开关封面列时这块位置都不动。
                          SizedBox(
                            width: cols.headTitle,
                            child: Row(
                              children: [
                                _headText(theme, '标题'),
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: showCover ? '隐藏封面列' : '显示封面列',
                                  iconSize: 16,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 24,
                                    height: 24,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: onToggleCover,
                                  icon: Icon(
                                    showCover
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 16,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          for (final col in columns) ...[
                            const SizedBox(width: _detailColGap),
                            SizedBox(
                              width: cols.widths[col] ?? 0,
                              child: _headText(theme, col.label),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // 右上角的列开关：点开勾选要显示哪几列，勾一下菜单不关。
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: KazumiMoreButton(
                          tooltip: '显示哪些列',
                          size: _detailMenuSlot,
                          iconSize: 16,
                          menuChildren: [
                            for (final col in _DetailCol.values)
                              MenuItemButton(
                                closeOnActivate: false,
                                onPressed: () => onToggleColumn(col),
                                leadingIcon: Icon(
                                  columns.contains(col)
                                      ? Icons.check_box_rounded
                                      : Icons.check_box_outline_blank_rounded,
                                  size: 20,
                                ),
                                child: Text(col.label),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(
              child: ListView(
                controller: controller,
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  for (final entry in entries)
                    _DetailRow(
                      entry: entry,
                      showCover: showCover,
                      columns: columns,
                      cols: cols,
                      onTap: () => onTap(entry),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _headText(ThemeData theme, String text) {
    return Text(
      text,
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}


/// 数据库表格的一行。悬停底色自己画（不用 InkWell 的水波纹：那层 high-light
/// 是按外层 Material 的坐标算的，会把高亮画到上一行甚至表头上），
/// 因此高亮永远只落在自己这一行里。
class _DetailRow extends StatefulWidget {
  const _DetailRow({
    required this.entry,
    required this.showCover,
    required this.columns,
    required this.cols,
    required this.onTap,
  });

  final AnimeEntry entry;
  final bool showCover;
  final List<_DetailCol> columns;
  final _DetailColumns cols;
  final VoidCallback onTap;

  @override
  State<_DetailRow> createState() => _DetailRowState();
}

class _DetailRowState extends State<_DetailRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entry = widget.entry;
    final pad = widget.showCover ? 8.0 : 10.0;
    // 四列各算什么，一次算好；只画 [widget.columns] 里的那几列。
    final cells = {
      _DetailCol.quarter: quarterLabelFromAirDate(entry.airDate),
      _DetailCol.start: entry.startCellLabel,
      _DetailCol.finish: entry.finishCellLabel,
      // 个人评分。没打分存的是 -1，和日期列一样显示破折号。
      _DetailCol.score: entry.score > 0
          ? entry.score.toStringAsFixed(1)
          : '—',
    };
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          padding: EdgeInsets.fromLTRB(
            _detailRowPadLeft,
            pad,
            _detailRowPadRight,
            pad,
          ),
          color: _hover
              ? colors.primary.withValues(alpha: 0.09)
              : Colors.transparent,
          child: Row(
            children: [
              if (widget.showCover)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 44,
                      height: 60,
                      child: _cover(entry),
                    ),
                  ),
                ),
              SizedBox(
                width: widget.cols.rowTitle,
                child: Text(
                  entry.displayTitle,
                  // 有封面时行高由 60 高的封面撑着，标题最多用满三行
                  // （一行够用就自然只占一行），再长才省略；
                  // 封面关掉后没有那 60 撑着，最多两行，免得一行占太高。
                  maxLines: widget.showCover ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              for (final col in widget.columns) ...[
                const SizedBox(width: _detailColGap),
                _cell(
                  theme,
                  colors,
                  cells[col] ?? '—',
                  widget.cols.widths[col] ?? 0,
                  col.label,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 一格数据。破折号按列标题字数补一点左距，才会落在标题文字的中心下方。
  Widget _cell(
    ThemeData theme,
    ColorScheme colors,
    String text,
    double width,
    String label,
  ) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: EdgeInsets.only(left: _dashInset(text, label)),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
