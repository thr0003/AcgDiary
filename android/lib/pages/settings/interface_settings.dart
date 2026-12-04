import 'package:flutter/material.dart';
import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/settings/settings_dropdown_tile.dart';
import 'package:acg_diary/bean/settings/settings_list.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/utils/device.dart';

class InterfaceSettingsPage extends StatefulWidget {
  const InterfaceSettingsPage({super.key});

  @override
  State<InterfaceSettingsPage> createState() => _InterfaceSettingsPageState();
}

class _InterfaceSettingsPageState extends State<InterfaceSettingsPage> {
  late String defaultPage;
  static const _exitBehaviorTitles = ['退出看番日记', '最小化至托盘', '每次都询问'];
  int _exitBehavior = GStorage.getSetting(
    SettingsKeys.exitBehavior,
  ).clamp(0, _exitBehaviorTitles.length - 1);

  // 启动页只留「日记」和「数据库」两个主界面；
  // 计划表 / 小组件 / 设置都不再作为可选启动页。
  static const Map<String, String> defaultPageMap = {
    '/tab/diary/': '日记',
    '/tab/anime/': '数据库',
  };

  @override
  void initState() {
    super.initState();
    defaultPage = GStorage.getSetting(SettingsKeys.defaultStartupPage);
  }

  void updateDefaultPage(String page) {
    GStorage.putSetting(SettingsKeys.defaultStartupPage, page);
    setState(() {
      defaultPage = page;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text('界面设置'),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: Text('启动'),
            tiles: [
              SettingsDropdownTile<String>(
                leading: Icons.home_rounded,
                title: const Text('启动界面设置'),
                description: const Text('设置应用开启时的默认页面'),
                value: defaultPage,
                options: defaultPageMap,
                fallbackLabel: '日记',
                onChanged: updateDefaultPage,
              ),
            ],
          ),
          if (isDesktop())
            SettingsSection(
              title: const Text('窗口行为'),
              tiles: [
                SettingsDropdownTile<int>(
                  leading: Icons.exit_to_app_rounded,
                  title: const Text('关闭窗口时'),
                  description: const Text('设置点击窗口关闭按钮后的行为'),
                  value: _exitBehavior,
                  options: {
                    for (var i = 0; i < _exitBehaviorTitles.length; i++)
                      i: _exitBehaviorTitles[i],
                  },
                  onChanged: (value) {
                    setState(() => _exitBehavior = value);
                    GStorage.putSetting(SettingsKeys.exitBehavior, value);
                  },
                ),
              ],
            ),
        ],
      ),
    );
  }
}
