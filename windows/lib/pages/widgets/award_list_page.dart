import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/widgets/award_project.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

enum _AwardMenuAction { rename, sort, delete }

/// 最佳盘点的项目列表：与从夯到拉 / 计划表同构。
class AwardListPage extends StatefulWidget {
  const AwardListPage({super.key});

  @override
  State<AwardListPage> createState() => _AwardListPageState();
}

class _AwardListPageState extends State<AwardListPage> {
  List<String> _order = const [];
  List<String> _orderBeforeSort = const [];
  bool _sorting = false;

  @override
  void initState() {
    super.initState();
    _order = [for (final item in WidgetStore.instance.allAwardProjects) item.id];
    WidgetStore.instance.addListener(_onChanged);
    // 进这一页时后台补一次缺失的封面缓存（换机 / 清缓存后旧路径会落空）。
    unawaited(WidgetStore.instance.healMissingCovers(tiers: false));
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
        _order = [
          for (final item in WidgetStore.instance.allAwardProjects) item.id,
        ];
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
    await WidgetStore.instance.reorderAwardProjects(_order);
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
        title: Text(initial.isEmpty ? '新建最佳盘点' : '重命名'),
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
    final project = await WidgetStore.instance.createAwardProject(name);
    if (!mounted) return;
    await context.pushNamed('/tab/widgets/awards/${project.id}');
  }

  Future<void> _rename(AwardProject project) async {
    final name = await _askName(initial: project.name);
    if (name == null || !mounted) return;
    await WidgetStore.instance.renameAwardProject(project.id, name);
  }

  Future<void> _delete(AwardProject project) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个项目？'),
        content: Text('「${project.name}」会被删除。奖项里的番剧没有进数据库，删了无法恢复。'),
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
    await WidgetStore.instance.deleteAwardProject(project.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final projects = [
      for (final id in _order) WidgetStore.instance.awardProjectById(id),
    ].whereType<AwardProject>().toList();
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
            '最佳盘点',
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
                  icon: Icons.grid_view_rounded,
                  title: '还没有最佳盘点',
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
                      child: _AwardProjectCard(
                        project: project,
                        index: index,
                        sorting: _sorting,
                        onTap: _sorting
                            ? null
                            : () => context.pushNamed(
                                '/tab/widgets/awards/${project.id}',
                              ),
                        onAction: (action) {
                          switch (action) {
                            case _AwardMenuAction.rename:
                              _rename(project);
                            case _AwardMenuAction.sort:
                              _startSort();
                            case _AwardMenuAction.delete:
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

class _AwardProjectCard extends StatelessWidget {
  const _AwardProjectCard({
    required this.project,
    required this.index,
    required this.sorting,
    required this.onTap,
    required this.onAction,
  });

  final AwardProject project;
  final int index;
  final bool sorting;
  final VoidCallback? onTap;
  final ValueChanged<_AwardMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final created = project.createdAt > 0
        ? formatDotDate(
            formatYmd(DateTime.fromMillisecondsSinceEpoch(project.createdAt)),
          )
        : '';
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
                child: Wrap(
                  spacing: 3,
                  runSpacing: 3,
                  children: [
                    for (var i = 0; i < 4; i++)
                      Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: i == 0
                              ? const Color(0xFFEF9F27)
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
                        '${project.awards.length} 个奖项',
                        '${project.rows}×${project.cols}',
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
                      onPressed: () => onAction(_AwardMenuAction.rename),
                    ),
                    KazumiMenuItem(
                      label: '排序',
                      onPressed: () => onAction(_AwardMenuAction.sort),
                    ),
                    const KazumiMenuDivider(),
                    KazumiMenuItem(
                      label: '删除',
                      destructive: true,
                      onPressed: () => onAction(_AwardMenuAction.delete),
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
