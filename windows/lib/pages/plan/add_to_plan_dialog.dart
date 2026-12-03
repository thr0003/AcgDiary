import 'package:flutter/material.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/modules/entry/anime_plan.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';

/// 把某条档案加进计划表：列出所有计划，点一下即加入（已加入的点一下移出）。
///
/// 档案页三点菜单里的「添加到计划」走这里；和计划详情页的「添加番剧」方向相反
/// —— 那边是先选计划再搜番，这里是先有番再选计划。
Future<void> showAddToPlanDialog(BuildContext context, String entryKey) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => AddToPlanDialog(entryKey: entryKey),
  );
}

class AddToPlanDialog extends StatefulWidget {
  const AddToPlanDialog({super.key, required this.entryKey});

  final String entryKey;

  @override
  State<AddToPlanDialog> createState() => _AddToPlanDialogState();
}

class _AddToPlanDialogState extends State<AddToPlanDialog> {
  @override
  void initState() {
    super.initState();
    LibraryStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// 计划详情页当前若是倒序，新条目应该插到数据最前，视图反转后才落在最下方。
  /// 这里读的是同一个全局设置，跟计划详情页那个「添加番剧」的判断口径一致。
  bool get _prepend => GStorage.getSetting(AppSettings.planReversed);

  Future<void> _toggle(AnimePlan plan) async {
    final store = LibraryStore.instance;
    if (plan.contains(widget.entryKey)) {
      await store.removeAnimeFromPlan(plan.id, widget.entryKey);
      if (!mounted) return;
      KazumiDialog.showToast(message: '已从「${plan.name}」移出');
      return;
    }
    final added = await store.addAnimeToPlan(
      plan.id,
      widget.entryKey,
      prepend: _prepend,
    );
    if (!mounted) return;
    KazumiDialog.showToast(
      message: added ? '已添加到「${plan.name}」' : '已经在计划里了',
    );
  }

  Future<void> _createPlan() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建计划'),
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
            child: const Text('新建'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    final plan = await LibraryStore.instance.createPlan(trimmed);
    await LibraryStore.instance.addAnimeToPlan(
      plan.id,
      widget.entryKey,
      prepend: _prepend,
    );
    if (!mounted) return;
    KazumiDialog.showToast(message: '已添加到「${plan.name}」');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final plans = LibraryStore.instance.allPlans;
    final maxHeight = (MediaQuery.sizeOf(context).height * 0.6).clamp(
      220.0,
      460.0,
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 440,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '添加到计划',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.outlineVariant),
              if (plans.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 26),
                  child: Column(
                    children: [
                      Icon(
                        Icons.playlist_add_rounded,
                        size: 26,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '还没有计划，先建一个',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: plans.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (context, index) {
                      final plan = plans[index];
                      final added = plan.contains(widget.entryKey);
                      return InkWell(
                        onTap: () => _toggle(plan),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      plan.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${plan.count} 部',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Icon(
                                added
                                    ? Icons.check_circle_rounded
                                    : Icons.add_circle_outline_rounded,
                                size: 20,
                                color: added
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              Divider(height: 1, color: colors.outlineVariant),
              InkWell(
                onTap: _createPlan,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.add, size: 18, color: colors.primary),
                      const SizedBox(width: 8),
                      Text(
                        '新建计划',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.primary,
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
    );
  }
}
