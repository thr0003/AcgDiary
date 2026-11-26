import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/navigation.dart';
import 'package:acg_diary/services/library/legacy_collect_import.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/platform/windows_shortcut.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';
import 'package:acg_diary/services/widgets/reminder_scheduler.dart';

/// 启动页：只做本应用真正需要的准备。
///
/// 相比 Kazumi 去掉了：规则（插件）初始化与联网更新、超分着色器复制、
/// 下载任务恢复、弹幕屏蔽同步、追番历史迁移。看番日记不播放视频，
/// 这些初始化既无用又会在启动时访问网络。
class InitPage extends StatefulWidget {
  const InitPage({super.key});

  @override
  State<InitPage> createState() => _InitPageState();
}

class _InitPageState extends State<InitPage> {
  @override
  void initState() {
    super.initState();
    unawaited(_initializeApp());
  }

  Future<void> _initializeApp() async {
    // 本地库（番剧档案 + 日记）是应用的根，先于一切页面打开。
    await LibraryStore.instance.init();
    // 小组件库（从夯到拉 / 最佳盘点 / 定时提醒）与自己一套 box。
    await WidgetStore.instance.init();
    // 私有图片目录的文件名索引：显示封面时要把文件名解析成本机路径。
    await CoverPaths.ensureLoaded();
    // 提醒调度要跟着应用一直跑，缩到托盘也不能停。
    ReminderScheduler.instance.start();
    // 第一次启动时，把 Kazumi 时期的追番收藏搬进「番剧」。
    await LegacyCollectImport.runIfNeeded();
    // WebDAV 自动拉取在后台跑，不阻塞首屏。
    unawaited(KanfanSync.instance.syncOnStartup());

    await _showShortcutDialog();

    if (!mounted) return;
    final stored = GStorage.getSetting(SettingsKeys.defaultStartupPage);
    final route = resolveStartupRoute(stored);
    // 旧数据里的启动页可能已经不存在，顺手写回，避免每次启动都纠正一遍。
    if (route != stored) {
      unawaited(GStorage.putSetting(SettingsKeys.defaultStartupPage, route));
    }
    context.navigate(route);
  }

  Future<void> _showShortcutDialog() async {
    if (!Platform.isWindows) return;
    if (GStorage.getSetting(SettingsKeys.shortcutDialogShown)) {
      return;
    }

    final create = await KazumiDialog.show<bool>(
      clickMaskDismiss: false,
      builder: (context) => AlertDialog(
        title: const Text('创建桌面快捷方式'),
        content: const Text('是否在桌面创建「看番日记」的快捷方式？'),
        actions: [
          TextButton(
            onPressed: () => KazumiDialog.dismiss(popWith: false),
            child: Text('暂不创建',
                style: TextStyle(color: Theme.of(context).colorScheme.outline)),
          ),
          TextButton(
            onPressed: () => KazumiDialog.dismiss(popWith: true),
            child: const Text('创建'),
          ),
        ],
      ),
    );

    await GStorage.putSetting(SettingsKeys.shortcutDialogShown, true);
    if (create ?? false) {
      final success = await WindowsShortcut.createDesktopShortcut();
      KazumiDialog.showToast(message: success ? '桌面快捷方式已创建' : '桌面快捷方式创建失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    return const LoadingWidget();
  }
}

class LoadingWidget extends StatelessWidget {
  const LoadingWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: Container());
  }
}
