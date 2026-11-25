import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/pages/about/about_module.dart';
import 'package:acg_diary/pages/logs/logs_page.dart';
import 'package:acg_diary/pages/settings/data_backup_page.dart';
import 'package:acg_diary/pages/settings/interface_settings.dart';
import 'package:acg_diary/pages/settings/settings_page.dart';
import 'package:acg_diary/pages/settings/storage_settings.dart';
import 'package:acg_diary/pages/settings/displaymode_settings.dart';
import 'package:acg_diary/pages/settings/theme_settings_page.dart';
import 'package:acg_diary/request/config/api_endpoints.dart';

final settingsModule = createModule(
  path: '/settings',
  register: (c) {
    c.route(
      '/',
      child: (context, state) => SettingsPage(location: state.uri.path),
      children: (sub) {
        sub
          ..route('/', child: (context, state) => const SettingsIndexPage())
          ..route('/theme',
              child: (context, state) => const ThemeSettingsPage())
          ..route(
            '/theme/display',
            child: (context, state) => const SetDisplayMode(),
          )
          ..route(
            '/interface',
            child: (context, state) => const InterfaceSettingsPage(),
          )
          ..route('/data', child: (context, state) => const DataBackupPage())
          ..route('/storage',
              child: (context, state) => const StorageSettingsPage())
          ..route('/storage/logs', child: (context, state) => const LogsPage())
          ..module(aboutModule);
      },
    );
    c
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
