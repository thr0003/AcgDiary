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
    final result = await _showReminderDialog(context, reminder: reminder);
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
      subtitle: reminder?.subtitle ?? '',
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
    final detail = reminder.scheduleLabel;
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
                      reminder.enabled ? detail : '$detail · 已关闭',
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

/// 自绘进场：轻微放大 + 淡入，比默认弹窗更利落。
Future<_ReminderDraft?> _showReminderDialog(
  BuildContext context, {
  ReminderItem? reminder,
}) {
  return showGeneralDialog<_ReminderDraft>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) => _ReminderDialog(reminder: reminder),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 重复规则选择：手机走底部弹层，宽屏走居中弹窗。
Future<int?> _showWeekdayPicker(BuildContext context, int current) {
  final body = _WeekdayPickerBody(current: current);
  if (MediaQuery.sizeOf(context).width < 600) {
    return showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(child: body),
      ),
    );
  }
  return showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SizedBox(width: 300, child: body),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _WeekdayPickerBody extends StatelessWidget {
  const _WeekdayPickerBody({required this.current});

  final int current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rows = <(int, String)>[
      (0, '每日'),
      for (var day = 1; day <= 7; day++) (day, '每${weekdayLabel(day)}'),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (value, label) in rows)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.of(context).pop(value),
                child: SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            label,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: value == current
                                  ? colors.primary
                                  : colors.onSurface,
                              fontWeight: value == current
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (value == current)
                          Icon(Icons.check, size: 18, color: colors.primary),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 一行「标签 — 当前值 ›」，点击弹出选择。
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right,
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

class _ReminderDraft {
  const _ReminderDraft({
    required this.title,
    required this.weekday,
    required this.hour,
    required this.minute,
    this.delete = false,
  });

  final String title;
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
  late int _weekday = widget.reminder?.weekday ?? 0;
  late TimeOfDay _time = TimeOfDay(
    hour: widget.reminder?.hour ?? 20,
    minute: widget.reminder?.minute ?? 0,
  );

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickWeekday() async {
    final picked = await _showWeekdayPicker(context, _weekday);
    if (picked != null && mounted) {
      setState(() => _weekday = picked);
    }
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
    final dayLabel = _weekday == 0 ? '每日' : '每${weekdayLabel(_weekday)}';
    final timeLabel = '${pad2(_time.hour)}:${pad2(_time.minute)}';
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isNew ? '新建提醒' : '编辑提醒',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                autofocus: isNew,
                maxLength: 40,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (_title.text.trim().isNotEmpty) _submit();
                },
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  labelText: '提醒内容',
                  hintText: '番剧名',
                  counterText: '',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.outlineVariant),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _SettingRow(label: '重复', value: dayLabel, onTap: _pickWeekday),
              _SettingRow(label: '时间', value: timeLabel, onTap: _pickTime),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (!isNew)
                    TextButton(
                      onPressed: () => _submit(delete: true),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.error,
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Text('删除'),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _title.text.trim().isEmpty ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                    ),
                    child: Text(isNew ? '新建' : '保存'),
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
