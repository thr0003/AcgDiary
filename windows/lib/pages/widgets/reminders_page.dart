import 'package:flutter/material.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/modules/widgets/reminder_item.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

/// 定时提醒：设「星期几 + 时刻」，到点弹一条桌面通知。
///
/// 应用缩到托盘后调度照常跑（见 ReminderScheduler），窗口关掉不会漏提醒。
class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key});

  @override
  State<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends State<RemindersPage> {
  @override
  void initState() {
    super.initState();
    WidgetStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    WidgetStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openEditor({ReminderItem? reminder}) async {
    final result = await showDialog<_ReminderDraft>(
      context: context,
      builder: (_) => _ReminderDialog(reminder: reminder),
    );
    if (result == null || !mounted) return;
    if (result.delete && reminder != null) {
      await WidgetStore.instance.deleteReminder(reminder.id);
      return;
    }
    if (result.title.trim().isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = ReminderItem(
      id: reminder?.id ?? 'reminder-$now',
      title: result.title.trim(),
      subtitle: result.subtitle.trim(),
      weekday: result.weekday,
      hour: result.hour,
      minute: result.minute,
      enabled: reminder?.enabled ?? true,
      lastFiredKey: reminder?.lastFiredKey ?? '',
      createdAt: reminder?.createdAt ?? now,
      updatedAt: now,
    );
    await WidgetStore.instance.saveReminder(saved);
  }

  Future<void> _toggle(ReminderItem reminder, bool enabled) async {
    await WidgetStore.instance.saveReminder(
      reminder.copyWith(enabled: enabled),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reminders = WidgetStore.instance.allReminders;
    return Scaffold(
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 72,
        title: Text(
          '定时提醒',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '新建提醒',
        shape: const CircleBorder(),
        onPressed: () => _openEditor(),
        child: const Icon(Icons.add),
      ),
      body: SafeArea(
        top: false,
        child: reminders.isEmpty
            ? const GeneralEmptyState(
                icon: Icons.alarm_outlined,
                title: '还没有提醒',
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final contentWidth = (constraints.maxWidth - 32).clamp(
                    0.0,
                    880.0,
                  );
                  final inset = (constraints.maxWidth - contentWidth) / 2;
                  return ListView.builder(
                    padding: EdgeInsets.fromLTRB(inset, 8, inset, 96),
                    itemCount: reminders.length,
                    itemBuilder: (context, index) {
                      final reminder = reminders[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _ReminderCard(
                          reminder: reminder,
                          onTap: () => _openEditor(reminder: reminder),
                          onToggle: (value) => _toggle(reminder, value),
                        ),
                      );
                    },
                  );
                },
              ),
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  const _ReminderCard({
    required this.reminder,
    required this.onTap,
    required this.onToggle,
  });

  final ReminderItem reminder;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final subtitle = [
      reminder.scheduleLabel,
      if (reminder.subtitle.trim().isNotEmpty) reminder.subtitle.trim(),
    ].join(' · ');
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      reminder.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: reminder.enabled
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      reminder.enabled ? subtitle : '$subtitle · 已关闭',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(value: reminder.enabled, onChanged: onToggle),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReminderDraft {
  const _ReminderDraft({
    required this.title,
    required this.subtitle,
    required this.weekday,
    required this.hour,
    required this.minute,
    this.delete = false,
  });

  final String title;
  final String subtitle;
  final int weekday;
  final int hour;
  final int minute;
  final bool delete;
}

class _ReminderDialog extends StatefulWidget {
  const _ReminderDialog({this.reminder});

  final ReminderItem? reminder;

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.reminder?.title ?? '',
  );
  late final TextEditingController _subtitle = TextEditingController(
    text: widget.reminder?.subtitle ?? '',
  );
  late int _weekday = widget.reminder?.weekday ?? 0;
  late TimeOfDay _time = TimeOfDay(
    hour: widget.reminder?.hour ?? 20,
    minute: widget.reminder?.minute ?? 0,
  );

  @override
  void dispose() {
    _title.dispose();
    _subtitle.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) {
      setState(() => _time = picked);
    }
  }

  void _submit({bool delete = false}) {
    Navigator.of(context).pop(
      _ReminderDraft(
        title: _title.text,
        subtitle: _subtitle.text,
        weekday: _weekday,
        hour: _time.hour,
        minute: _time.minute,
        delete: delete,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isNew = widget.reminder == null;
    return AlertDialog(
      title: Text(isNew ? '新建提醒' : '编辑提醒'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              maxLength: 40,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '提醒内容',
                hintText: '番剧名',
              ),
            ),
            TextField(
              controller: _subtitle,
              maxLength: 40,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: '副标题（可留空）',
                hintText: '第 12 话',
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _weekday,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '重复'),
                    items: [
                      const DropdownMenuItem(value: 0, child: Text('每日')),
                      for (var day = 1; day <= 7; day++)
                        DropdownMenuItem(
                          value: day,
                          child: Text('每${weekdayLabel(day)}'),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _weekday = value ?? 0),
                  ),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: _pickTime,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 52),
                    foregroundColor: colors.onSurface,
                  ),
                  child: Text(
                    '${pad2(_time.hour)}:${pad2(_time.minute)}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        if (!isNew)
          TextButton(
            onPressed: () => _submit(delete: true),
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(isNew ? '新建' : '保存'),
        ),
      ],
    );
  }
}
