import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_plan.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/plan/plan_search_dialog.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

enum _PlanRowAction { detail, sort, delete }

class PlanDetailPage extends StatefulWidget {
  const PlanDetailPage({super.key, required this.planId});

  final String planId;

  @override
  State<PlanDetailPage> createState() => _PlanDetailPageState();
}

class _PlanDetailPageState extends State<PlanDetailPage> {
  AnimePlan? _plan;
  List<String> _order = const [];
  List<String> _orderBeforeSort = const [];
  bool _sorting = false;

  @override
  void initState() {
    super.initState();
    _plan = LibraryStore.instance.planById(widget.planId);
    _order = List<String>.of(_plan?.entryKeys ?? const []);
    LibraryStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {
      _plan = LibraryStore.instance.planById(widget.planId);
      if (!_sorting) {
        _order = List<String>.of(_plan?.entryKeys ?? const []);
      }
    });
  }

  void _openDetail(AnimeEntry entry) {
    context.pushNamed(
      '/animeDetail/',
      arguments: AnimeDetailArgs(key: entry.key),
    );
  }

  Future<void> _remove(AnimeEntry entry) async {
    await LibraryStore.instance.removeAnimeFromPlan(widget.planId, entry.key);
    if (!mounted) return;
    KazumiDialog.showToast(message: '已从计划移除');
  }

  void _startSort() {
    setState(() {
      _sorting = true;
      _orderBeforeSort = List<String>.of(_order);
    });
  }

  Future<void> _finishSort() async {
    await LibraryStore.instance.reorderPlanEntries(widget.planId, _order);
    if (!mounted) return;
    setState(() => _sorting = false);
  }

  void _cancelSort() {
    setState(() {
      _order = List<String>.of(_orderBeforeSort);
      _sorting = false;
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    if (!_sorting) return;
    setState(() {
      final item = _order.removeAt(oldIndex);
      _order.insert(newIndex, item);
    });
  }

  Future<void> _addAnime() async {
    await showPlanSearchDialog(context, widget.planId);
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    if (plan == null) {
      return Scaffold(
        appBar: const SysAppBar(title: Text('计划表')),
        body: const Center(child: Text('这个计划已经不在了')),
      );
    }
    final entries = [
      for (final key in _order) LibraryStore.instance.animeByKey(key),
    ].whereType<AnimeEntry>().toList();
    return PopScope(
      canPop: !_sorting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _sorting) _cancelSort();
      },
      child: Scaffold(
        appBar: SysAppBar(
          title: Text(plan.name, overflow: TextOverflow.ellipsis),
          actions: _sorting
              ? [
                  FilledButton(
                    onPressed: _finishSort,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                    ),
                    child: const Text('完成'),
                  ),
                  TextButton(
                    onPressed: _cancelSort,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.only(left: 10, right: 4),
                    ),
                    child: const Text('取消'),
                  ),
                ]
              : null,
        ),
        floatingActionButton: _sorting
            ? null
            : FloatingActionButton(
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
              _PlanTableHeader(sorting: _sorting),
              Divider(
                height: 1,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              Expanded(
                child: entries.isEmpty
                    ? const GeneralEmptyState(
                        icon: Icons.video_library_outlined,
                        title: '计划里还没有番剧',
                      )
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: entries.length,
                        onReorderItem: _onReorder,
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          return _PlanRow(
                            key: ValueKey(entry.key),
                            entry: entry,
                            index: index,
                            sorting: _sorting,
                            onTap: () => _openDetail(entry),
                            onAction: (action) {
                              switch (action) {
                                case _PlanRowAction.detail:
                                  _openDetail(entry);
                                case _PlanRowAction.sort:
                                  _startSort();
                                case _PlanRowAction.delete:
                                  _remove(entry);
                              }
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanTableHeader extends StatelessWidget {
  const _PlanTableHeader({required this.sorting});

  final bool sorting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Row(
        children: [
          SizedBox(width: sorting ? 52 : 28),
          SizedBox(width: 40),
          const SizedBox(width: 12),
          Expanded(flex: 4, child: Text('标题', style: style)),
          Expanded(flex: 2, child: Text('放送', style: style)),
          Expanded(flex: 3, child: Text('标签', style: style)),
          const SizedBox(width: 40),
        ],
      ),
    );
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    super.key,
    required this.entry,
    required this.index,
    required this.sorting,
    required this.onTap,
    required this.onAction,
  });

  final AnimeEntry entry;
  final int index;
  final bool sorting;
  final VoidCallback onTap;
  final ValueChanged<_PlanRowAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final watched = entry.status == AnimeStatus.watched;
    return Material(
      color: sorting
          ? colors.surfaceContainerLow.withValues(alpha: 0.5)
          : watched
          ? colors.surfaceContainerHighest.withValues(alpha: 0.45)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Opacity(
          opacity: watched ? 0.55 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                if (sorting)
                  SizedBox(
                    width: 52,
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Text(
                          '${index + 1}'.padLeft(2, '0'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SizedBox(
                    width: 28,
                    child: Text(
                      '${index + 1}'.padLeft(2, '0'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 40,
                    height: 54,
                    child: EntryCover(
                      url: entry.coverSource,
                      placeholderColor: colors.surfaceContainerHighest,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: Text(
                    entry.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    quarterLabelFromAirDate(entry.airDate),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(flex: 3, child: _TagCell(tags: entry.personalTags)),
                if (sorting)
                  const SizedBox(width: 40)
                else
                  SizedBox(
                    width: 40,
                    child: PopupMenuButton<_PlanRowAction>(
                      tooltip: '更多',
                      position: PopupMenuPosition.under,
                      icon: const Icon(Icons.more_horiz, size: 20),
                      onSelected: onAction,
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: _PlanRowAction.detail,
                          child: Text('详情页'),
                        ),
                        PopupMenuItem(
                          value: _PlanRowAction.sort,
                          child: Text('排序'),
                        ),
                        PopupMenuDivider(),
                        PopupMenuItem(
                          value: _PlanRowAction.delete,
                          child: Text('删除'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TagCell extends StatelessWidget {
  const _TagCell({required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (tags.isEmpty) {
      return Text(
        '—',
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      );
    }
    final shown = tags.take(2).toList();
    final rest = tags.length - shown.length;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tag in shown)
          Flexible(
            child: Container(
              margin: const EdgeInsets.only(right: 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
          ),
        if (rest > 0)
          Text(
            '+$rest',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colors.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
