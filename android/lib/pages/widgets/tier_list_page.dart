import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/widgets/tier_list_project.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

enum _TierMenuAction { rename, sort, delete }

/// 从夯到拉的项目列表：与计划表同构（FAB 新建、卡片三点菜单、拖动排序）。
class TierListPage extends StatefulWidget {
  const TierListPage({super.key});

  @override
  State<TierListPage> createState() => _TierListPageState();
}

class _TierListPageState extends State<TierListPage> {
  List<String> _order = const [];
  List<String> _orderBeforeSort = const [];
  bool _sorting = false;

  @override
  void initState() {
    super.initState();
    _order = [for (final item in WidgetStore.instance.allTierLists) item.id];
    WidgetStore.instance.addListener(_onChanged);
    // 进这一页时后台补一次缺失的封面缓存（换机 / 清缓存后旧路径会落空）。
    unawaited(WidgetStore.instance.healMissingCovers(awards: false));
  }

  @override
  void dispose() {
    WidgetStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {
      if (!_sorting) {
        _order = [for (final item in WidgetStore.instance.allTierLists) item.id];
      }
    });
  }

  void _startSort() {
    setState(() {
      _sorting = true;
      _orderBeforeSort = List<String>.of(_order);
    });
  }

  Future<void> _finishSort() async {
    await WidgetStore.instance.reorderTierLists(_order);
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

  Future<String?> _askName({String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(initial.isEmpty ? '新建从夯到拉' : '重命名'),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: '项目名'),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(initial.isEmpty ? '新建' : '保存'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    final trimmed = name?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _create() async {
    final name = await _askName();
    if (name == null || !mounted) return;
    final project = await WidgetStore.instance.createTierList(name);
    if (!mounted) return;
    await context.pushNamed('/tab/widgets/tier/${project.id}');
  }

  Future<void> _rename(TierListProject project) async {
    final name = await _askName(initial: project.name);
    if (name == null || !mounted) return;
    await WidgetStore.instance.renameTierList(project.id, name);
  }

  Future<void> _delete(TierListProject project) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个项目？'),
        content: Text('「${project.name}」会被删除。里面的番剧没有进数据库，删了无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await WidgetStore.instance.deleteTierList(project.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final projects = [
      for (final id in _order) WidgetStore.instance.tierListById(id),
    ].whereType<TierListProject>().toList();
    return PopScope(
      canPop: !_sorting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _sorting) _cancelSort();
      },
      child: Scaffold(
        appBar: SysAppBar(
          needTopOffset: false,
          toolbarHeight: 72,
          title: Text(
            '从夯到拉',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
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
                onPressed: _create,
                tooltip: '新建项目',
                shape: const CircleBorder(),
                child: const Icon(Icons.add),
              ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: projects.isEmpty
              ? const GeneralEmptyState(
                  icon: Icons.view_stream_outlined,
                  title: '还没有分级榜单',
                )
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: projects.length,
                  onReorderItem: _onReorder,
                  itemBuilder: (context, index) {
                    final project = projects[index];
                    return Padding(
                      key: ValueKey(project.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _TierProjectCard(
                        project: project,
                        index: index,
                        sorting: _sorting,
                        onTap: _sorting
                            ? null
                            : () => context.pushNamed(
                                '/tab/widgets/tier/${project.id}',
                              ),
                        onAction: (action) {
                          switch (action) {
                            case _TierMenuAction.rename:
                              _rename(project);
                            case _TierMenuAction.sort:
                              _startSort();
                            case _TierMenuAction.delete:
                              _delete(project);
                          }
                        },
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _TierProjectCard extends StatelessWidget {
  const _TierProjectCard({
    required this.project,
    required this.index,
    required this.sorting,
    required this.onTap,
    required this.onAction,
  });

  final TierListProject project;
  final int index;
  final bool sorting;
  final VoidCallback? onTap;
  final ValueChanged<_TierMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final created = project.createdAt > 0
        ? formatDotDate(
            formatYmd(DateTime.fromMillisecondsSinceEpoch(project.createdAt)),
          )
        : '';
    final tierColors = [
      for (final group in project.tiers.take(3)) Color(group.colorValue),
    ];
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(sorting ? 8 : 16, 14, 8, 14),
          child: Row(
            children: [
              if (sorting)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ReorderableDragStartListener(
                    index: index,
                    child: Icon(
                      Icons.drag_indicator_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: 20,
                        height: 4,
                        margin: EdgeInsets.only(bottom: i == 2 ? 0 : 3),
                        decoration: BoxDecoration(
                          color: i < tierColors.length
                              ? tierColors[i]
                              : colors.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        '${project.tierCount} 档',
                        '${project.itemCount} 部',
                        if (created.isNotEmpty) created,
                      ].join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (sorting)
                const SizedBox(width: 8)
              else
                KazumiMoreButton(
                  menuChildren: [
                    KazumiMenuItem(
                      label: '重命名',
                      onPressed: () => onAction(_TierMenuAction.rename),
                    ),
                    KazumiMenuItem(
                      label: '排序',
                      onPressed: () => onAction(_TierMenuAction.sort),
                    ),
                    const KazumiMenuDivider(),
                    KazumiMenuItem(
                      label: '删除',
                      destructive: true,
                      onPressed: () => onAction(_TierMenuAction.delete),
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
