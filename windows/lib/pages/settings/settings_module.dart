import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/pages/about/about_module.dart';
import 'package:acg_diary/pages/logs/logs_page.dart';
import 'package:acg_diary/pages/settings/data_backup_page.dart';
import 'package:acg_diary/pages/settings/interface_settings.dart';
import 'package:acg_diary/pages/settings/settings_page.dart';
import 'package:acg_diary/pages/settings/storage_settings.dart';
import 'package:acg_diary/pages/settings/sync_conflict_page.dart';
import 'package:acg_diary/pages/settings/displaymode_settings.dart';
import 'package:acg_diary/pages/settings/theme_settings_page.dart';
import 'package:acg_diary/pages/settings/webdav_sync_page.dart';
import 'package:acg_diary/request/config/api_endpoints.dart';

/// 设置页的子页（外观 / 界面 / 数据与备份 / WebDAV 同步 / 存储与日志 / 关于…）。
/// 电脑端与手机横屏：做设置页右侧的面板（双栏，左分类栏与导航栏都常驻），
/// 由 `settingsModule` 的 children 注册；手机竖屏没有双栏，这些子页就是二级
/// 页面，改走 `settingsPagesModule` 的根级路由整页打开（不显示底栏）。
void _registerSettingsPanes(ModularContext sub) {
  sub
    ..route('/theme', child: (context, state) => const ThemeSettingsPage())
    ..route('/theme/display', child: (context, state) => const SetDisplayMode())
    ..route(
      '/interface',
      child: (context, state) => const InterfaceSettingsPage(),
    )
    ..route('/data', child: (context, state) => const DataBackupPage())
    ..route('/sync', child: (context, state) => const WebDavSyncPage())
    ..route('/storage', child: (context, state) => const StorageSettingsPage())
    ..route('/storage/logs', child: (context, state) => const LogsPage())
    ..route(
      '/storage/sync-conflicts',
      child: (context, state) => const SyncConflictPage(),
    )
    ..module(aboutModule);
}

/// 设置是一级页面（底栏 / 侧栏的一项）：路由本身不做动画。
final settingsModule = createModule(
  path: '/settings',
  register: (c) {
    c
      ..route(
        '/',
        transition: TransitionType.none,
        child: (context, state) => SettingsPage(location: state.uri.path),
        children: (sub) {
          sub.route('/', child: (context, state) => const SettingsIndexPage());
          _registerSettingsPanes(sub);
        },
      )
      // 根级相对路由（`/tab/settings/about/license`）：许可证浏览器要盖住
      // 设置页的双栏骨架，不能塞进设置面板的 outlet 里。
      ..route(
        '/about/license',
        child: (context, state) => const LicensePage(
          applicationName: 'AcgDiary',
          applicationVersion: ApiEndpoints.version,
          applicationLegalese:
              '看番日记 · 基于 Kazumi 修改 · GNU General Public License v3.0',
        ),
      );
  },
);

/// 手机竖屏下的设置子页：二级页面，根级路由整页覆盖导航壳（不显示底栏），
/// 并与其它二级页面一样走 `pageTransitionsTheme2024` 的转场动画。
final settingsPagesModule = createModule(
  path: '/settings',
  register: _registerSettingsPanes,
);
