import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/modules/entry/anime_plan.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

enum _PlanMenuAction { rename, sort, delete }

class PlanPage extends StatefulWidget {
  const PlanPage({super.key});

  @override
  State<PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<PlanPage> {
  List<String> _order = const [];
  List<String> _orderBeforeSort = const [];
  bool _sorting = false;

  @override
  void initState() {
    super.initState();
    _order = [for (final plan in LibraryStore.instance.allPlans) plan.id];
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
      if (!_sorting) {
        _order = [for (final plan in LibraryStore.instance.allPlans) plan.id];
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
    await LibraryStore.instance.reorderPlans(_order);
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
        title: Text(initial.isEmpty ? '新建计划' : '重命名计划'),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: '计划名'),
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

  Future<void> _createPlan() async {
    final name = await _askName();
    if (name == null || !mounted) return;
    final plan = await LibraryStore.instance.createPlan(name);
    if (!mounted) return;
    await context.pushNamed('/tab/plan/${plan.id}');
  }

  Future<void> _rename(AnimePlan plan) async {
    final name = await _askName(initial: plan.name);
    if (name == null || !mounted) return;
    await LibraryStore.instance.renamePlan(plan.id, name);
  }

  Future<void> _delete(AnimePlan plan) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个计划？'),
        content: Text('「${plan.name}」会被删除，计划里的番剧仍留在资料库。'),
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
    await LibraryStore.instance.deletePlan(plan.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plans = [
      for (final id in _order) LibraryStore.instance.planById(id),
    ].whereType<AnimePlan>().toList();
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
            '计划表',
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
                onPressed: _createPlan,
                tooltip: '新建计划',
                shape: const CircleBorder(),
                child: const Icon(Icons.add),
              ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: plans.isEmpty
              ? const GeneralEmptyState(
                  icon: Icons.event_note_outlined,
                  title: '还没有计划',
                )
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: plans.length,
                  onReorderItem: _onReorder,
                  itemBuilder: (context, index) {
                    final plan = plans[index];
                    return Padding(
                      key: ValueKey(plan.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _PlanCard(
                        plan: plan,
                        index: index,
                        sorting: _sorting,
                        onTap: _sorting
                            ? null
                            : () => context.pushNamed('/tab/plan/${plan.id}'),
                        onAction: (action) {
                          switch (action) {
                            case _PlanMenuAction.rename:
                              _rename(plan);
                            case _PlanMenuAction.sort:
                              _startSort();
                            case _PlanMenuAction.delete:
                              _delete(plan);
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

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.index,
    required this.sorting,
    required this.onTap,
    required this.onAction,
  });

  final AnimePlan plan;
  final int index;
  final bool sorting;
  final VoidCallback? onTap;
  final ValueChanged<_PlanMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final created = plan.createdAt > 0
        ? formatDotDate(
            formatYmd(DateTime.fromMillisecondsSinceEpoch(plan.createdAt)),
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
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.event_note_rounded,
                  size: 22,
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        '${plan.count} 部',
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
                PopupMenuButton<_PlanMenuAction>(
                  tooltip: '更多',
                  position: PopupMenuPosition.under,
                  onSelected: onAction,
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _PlanMenuAction.rename,
                      child: Text('重命名'),
                    ),
                    PopupMenuItem(
                      value: _PlanMenuAction.sort,
                      child: Text('排序'),
                    ),
                    PopupMenuDivider(),
                    PopupMenuItem(
                      value: _PlanMenuAction.delete,
                      child: Text('删除'),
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
