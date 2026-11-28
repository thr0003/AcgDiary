import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_sort.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';
import 'package:acg_diary/utils/device.dart';
import 'package:acg_diary/utils/kf_date.dart';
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
  final TextEditingController _search = TextEditingController();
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
    LibraryStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onChanged);
    _search.dispose();
    super.dispose();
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
    setState(() => _status = status);
  }

  Future<void> _setSort(AnimeSort sort) async {
    setState(() => _sort = sort);
    await GStorage.putSetting(AppSettings.animeSort, sort.name);
  }

  Future<void> _toggleDirection() async {
    setState(() => _ascending = !_ascending);
    await GStorage.putSetting(AppSettings.animeSortAscending, _ascending);
  }

  Future<void> _setView(AnimeView view) async {
    setState(() => _view = view);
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

  Future<void> _changeStatusOf(AnimeEntry entry, AnimeStatus status) async {
    await LibraryStore.instance.setAnimeStatus(entry.key, status);
    if (!mounted) return;
    KazumiDialog.showToast(message: '已改为「${status.label}」');
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final report = await KanfanSync.instance.syncNow();
      if (!mounted) return;
      KazumiDialog.showToast(
        message: switch (report.outcome) {
          SyncOutcome.notConfigured => '还没有配置 WebDAV',
          SyncOutcome.failed => '同步失败：${report.message}',
          _ => '同步完成，合并 ${report.remoteChanged} 条',
        },
      );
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
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              onPressed: _syncing ? null : _sync,
              icon: _syncing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded, size: 18),
              label: const Text('同步'),
            ),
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
                          onChanged: (_) => setState(() {}),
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
                          setState(() {
                            if (!_tagFilter.remove(tag)) _tagFilter.add(tag);
                          });
                        },
                        onMatchAllChanged: (value) {
                          setState(() => _tagFilterAll = value);
                        },
                        onClear: () => setState(_tagFilter.clear),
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
                        onTap: _openDetail,
                      ),
                      AnimeView.list => _AnimeList(
                        entries: entries,
                        onTap: _openDetail,
                        onStatusChanged: _changeStatusOf,
                      ),
                      AnimeView.detail => _DetailTable(
                        entries: entries,
                        showCover: _showCover,
                        onToggleCover: () async {
                          setState(() => _showCover = !_showCover);
                          await GStorage.putSetting(
                            AppSettings.animeDetailShowCover,
                            _showCover,
                          );
                        },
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
      alignmentOffset: const Offset(0, 6),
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
      alignmentOffset: const Offset(0, 6),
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

Color _statusColor(BuildContext context, AnimeStatus status) {
  final colors = Theme.of(context).colorScheme;
  return switch (status) {
    AnimeStatus.watching => colors.primaryContainer,
    AnimeStatus.wantToWatch => colors.secondaryContainer,
    AnimeStatus.watched => colors.tertiaryContainer,
    AnimeStatus.upcoming => colors.surfaceContainerHighest,
  };
}

Color _onStatusColor(BuildContext context, AnimeStatus status) {
  final colors = Theme.of(context).colorScheme;
  return switch (status) {
    AnimeStatus.watching => colors.onPrimaryContainer,
    AnimeStatus.wantToWatch => colors.onSecondaryContainer,
    AnimeStatus.watched => colors.onTertiaryContainer,
    AnimeStatus.upcoming => colors.onSurfaceVariant,
  };
}

class _CoverWall extends StatelessWidget {
  const _CoverWall({required this.entries, required this.onTap});

  final List<AnimeEntry> entries;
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
    required this.onTap,
    required this.onStatusChanged,
  });

  final List<AnimeEntry> entries;
  final ValueChanged<AnimeEntry> onTap;
  final void Function(AnimeEntry entry, AnimeStatus status) onStatusChanged;

  static const double _gap = 10;
  static const double _minCardWidth = 200;
  static const double _pagePadding = 16;

  @override
  Widget build(BuildContext context) {
    final isPhonePortrait =
        !isDesktop() &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    return LayoutBuilder(
      builder: (context, constraints) {
        final avail = constraints.maxWidth - _pagePadding * 2;
        final columns = isPhonePortrait
            ? 2
            : ((avail + _gap) / (_minCardWidth + _gap)).floor().clamp(2, 12);
        final cardWidth = (avail - _gap * (columns - 1)) / columns;
        return GridView.builder(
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
            onStatusChanged: onStatusChanged,
          ),
        );
      },
    );
  }
}

class _AnimeListTile extends StatelessWidget {
  const _AnimeListTile({
    required this.entry,
    required this.onTap,
    required this.onStatusChanged,
  });

  final AnimeEntry entry;
  final VoidCallback onTap;
  final void Function(AnimeEntry entry, AnimeStatus status) onStatusChanged;

  static const double _titleFontSize = 12;
  static const double _titleHeight = 1.3;
  static const double _titleLineBox = _titleFontSize * _titleHeight;

  /// 右下角状态胶囊占掉的高度（含它与标题之间的 2dp 间距）。
  static const double _statusChipBand = 17;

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
            // 上下各留 8，封面高度正好等于内容区高度；左右与图文间距同样都是 8。
            final coverHeight = (constraints.maxHeight - 16).clamp(
              0.0,
              double.infinity,
            );
            // 窗口再窄也不让三行字撑破卡片：扣掉右下角状态胶囊后能放几行就放几行。
            final titleLines = ((coverHeight - _statusChipBand) / _titleLineBox)
                .floor()
                .clamp(1, 3);
            return Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                // 撑满高度，右侧那一列才能把状态胶囊压到卡片底部。
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(width: coverHeight * 2 / 3, child: _cover(entry)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          // 标题顶部对齐：所有卡片的第一行都贴在同一个高度上，
                          // 不随行数上下浮动。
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
                        Align(
                          alignment: Alignment.bottomRight,
                          child: _StatusMenuButton(
                            entry: entry,
                            onSelected: onStatusChanged,
                          ),
                        ),
                      ],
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

/// 卡片右下角的状态胶囊：点开直接改状态，改完会触发日期自动填充。
class _StatusMenuButton extends StatelessWidget {
  const _StatusMenuButton({required this.entry, required this.onSelected});

  final AnimeEntry entry;
  final void Function(AnimeEntry entry, AnimeStatus status) onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = _onStatusColor(context, entry.status);
    return PopupMenuButton<AnimeStatus>(
      tooltip: '修改状态',
      position: PopupMenuPosition.under,
      // 自定义 child 的水波默认是方角，给个圆角让它跟胶囊一致。
      borderRadius: BorderRadius.circular(12),
      onSelected: (status) => onSelected(entry, status),
      itemBuilder: (context) => [
        for (final status in AnimeStatus.values)
          PopupMenuItem(value: status, child: Text(status.label)),
      ],
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 1, 3, 1),
        decoration: BoxDecoration(
          color: _statusColor(context, entry.status),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              entry.status.label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                height: 1.2,
                color: foreground,
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 14, color: foreground),
          ],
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

/// 详细信息表的列间距与三列的最小宽度。日期列按最长文本「2025.12.19」（约 54.4）
/// 留出余量定下限，屏幕再窄也不会把日期挤成省略号 —— 空间不够时只压缩标题；
/// 空间富余时（桌面宽屏）按 4:2:2:2 的比例一起放大，排布才均匀。
const double _detailColGap = 10;
const double _detailQuarterMinWidth = 70;
const double _detailDateMinWidth = 58;

/// 算好的列宽。表头标题列比数据行宽出封面那 56：表头没有封面占位，
/// 靠这 56 抵消下方封面，后面三列的起点才能和数据行对齐。
class _DetailColumns {
  const _DetailColumns({
    required this.headTitle,
    required this.rowTitle,
    required this.quarter,
    required this.date,
  });

  final double headTitle;
  final double rowTitle;
  final double quarter;
  final double date;

  static _DetailColumns of(double maxWidth, {required bool showCover}) {
    const pad = 32.0; // 行 / 表头左右各 16
    const cover = 56.0; // 封面 44 + 右侧 12
    final rowInner = maxWidth - pad - (showCover ? cover : 0);
    // 先按 4:2:2:2 十等份算比例宽度，不够最小值的用最小值。
    final unit = (rowInner - _detailColGap * 3) / 10;
    final quarter = unit * 2 > _detailQuarterMinWidth
        ? unit * 2
        : _detailQuarterMinWidth;
    final date = unit * 2 > _detailDateMinWidth ? unit * 2 : _detailDateMinWidth;
    final rawTitle = rowInner - _detailColGap * 3 - quarter - date * 2;
    final rowTitle = rawTitle > 0 ? rawTitle : 0.0;
    return _DetailColumns(
      headTitle: rowTitle + (showCover ? cover : 0),
      rowTitle: rowTitle,
      quarter: quarter,
      date: date,
    );
  }
}

class _DetailTable extends StatelessWidget {
  const _DetailTable({
    required this.entries,
    required this.showCover,
    required this.onToggleCover,
    required this.onTap,
  });

  final List<AnimeEntry> entries;
  final bool showCover;
  final VoidCallback onToggleCover;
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
        );
        return Column(
          children: [
            // 表头放在滚动区外面：列表往下滑时这一行一直置顶。
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: SizedBox(
                height: 40,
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
                    const SizedBox(width: _detailColGap),
                    SizedBox(
                      width: cols.quarter,
                      child: _headText(theme, '放送'),
                    ),
                    const SizedBox(width: _detailColGap),
                    SizedBox(
                      width: cols.date,
                      child: _headText(theme, '开始看'),
                    ),
                    const SizedBox(width: _detailColGap),
                    SizedBox(
                      width: cols.date,
                      child: _headText(theme, '看完'),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  for (final entry in entries)
                    _DetailRow(
                      entry: entry,
                      showCover: showCover,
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
    required this.cols,
    required this.onTap,
  });

  final AnimeEntry entry;
  final bool showCover;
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
    final quarter = quarterLabelFromAirDate(entry.airDate);
    final startText = entry.startCellLabel;
    final finishText = entry.finishCellLabel;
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
          padding: EdgeInsets.fromLTRB(16, pad, 16, pad),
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
                  // （一行够用就自然只占一行），再长才省略。
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: _detailColGap),
              SizedBox(
                width: widget.cols.quarter,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: _dashInset(quarter, '放送'),
                  ),
                  child: Text(
                    quarter,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: _detailColGap),
              SizedBox(
                width: widget.cols.date,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: _dashInset(startText, '开始看'),
                  ),
                  child: Text(
                    startText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: _detailColGap),
              SizedBox(
                width: widget.cols.date,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: _dashInset(finishText, '看完'),
                  ),
                  child: Text(
                    finishText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
