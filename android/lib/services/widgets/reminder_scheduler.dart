import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'package:acg_diary/modules/widgets/reminder_item.dart';
import 'package:acg_diary/navigation.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/widgets/desktop_notification.dart';

/// 定时提醒的调度器。
///
/// 应用缩到系统托盘后 Dart 的定时器照常运行（窗口隐藏不暂停事件循环），
/// 所以不需要 Windows 计划任务，也不需要新集检查那套「启动时补弹」。
class ReminderScheduler {
  ReminderScheduler._();

  static final ReminderScheduler instance = ReminderScheduler._();

  static const Duration _interval = Duration(seconds: 20);

  Timer? _timer;
  bool _started = false;
  bool _ticking = false;

  bool get isRunning => _started;

  void start() {
    if (_started) return;
    _started = true;
    unawaited(_tick());
    _timer = Timer.periodic(_interval, (_) => unawaited(_tick()));
    KazumiLogger().i('Reminder: 调度器已启动');
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _started = false;
  }

  Future<void> _tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      final reminders = WidgetStore.instance.allReminders;
      if (reminders.isEmpty) return;
      final now = DateTime.now();
      for (final reminder in reminders) {
        if (!reminder.shouldFireAt(now)) continue;
        // 先落标记再弹，避免同一分钟内重复触发。
        await WidgetStore.instance.markReminderFired(
          reminder.id,
          reminder.firedKeyFor(now),
        );
        await _fire(reminder);
      }
    } catch (e) {
      KazumiLogger().e('Reminder: 调度异常', error: e);
    } finally {
      _ticking = false;
    }
  }

  Future<void> _fire(ReminderItem reminder) async {
    final detail = reminder.subtitle.trim().isEmpty
        ? reminder.scheduleLabel
        : '${reminder.subtitle.trim()} · ${reminder.scheduleLabel}';
    final shown = await DesktopNotification.show(
      title: '该追番啦',
      body: '${reminder.title} · $detail',
    );
    KazumiLogger().i(
      'Reminder: 触发 ${reminder.title} ${reminder.timeLabel} '
      '(toast=${shown ? "ok" : "failed"})',
    );
    if (!shown) {
      _showInAppFallback(reminder);
    }
  }

  /// 通知发不出去时，至少别让提醒白响：窗口可见就弹一条应用内提示。
  Future<void> _showInAppFallback(ReminderItem reminder) async {
    final messenger = rootScaffoldMessengerKey.currentState;
    if (messenger == null) return;
    try {
      if (!await windowManager.isVisible()) return;
    } catch (_) {
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text('该追番啦 · ${reminder.title}'),
        duration: const Duration(seconds: 6),
      ),
    );
  }
}
