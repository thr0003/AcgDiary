import 'package:flutter/material.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';

class SettingsPaneScope extends InheritedWidget {
  const SettingsPaneScope({
    super.key,
    required this.embedded,
    required this.showBackButton,
    required this.onBack,
    required super.child,
  });

  final bool embedded;
  final bool showBackButton;
  final VoidCallback onBack;

  static SettingsPaneScope? of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<SettingsPaneScope>();
  }

  @override
  bool updateShouldNotify(SettingsPaneScope oldWidget) {
    return embedded != oldWidget.embedded ||
        showBackButton != oldWidget.showBackButton ||
        onBack != oldWidget.onBack;
  }
}

/// 设置子页的跳转路径。
///
/// 双栏（电脑端 / 手机横屏）里子页是设置页右面板，走 `/tab/settings/...`
/// 由设置页自己的 outlet 接管；整页模式（手机竖屏）里子页是二级页面，走
/// `/settings/...` 的根级路由，整页覆盖导航壳。读取用非订阅方式，可以在
/// 回调里安全调用。
String settingsPanePath(BuildContext context, String subPath) {
  final scope = context
      .getElementForInheritedWidgetOfExactType<SettingsPaneScope>()
      ?.widget as SettingsPaneScope?;
  return (scope?.embedded ?? false)
      ? '/tab/settings$subPath'
      : '/settings$subPath';
}

class SettingsDetailScaffold extends StatelessWidget {
  const SettingsDetailScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.leading,
    this.floatingActionButton,
    this.bottomNavigationBar,
  });

  final Widget title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? leading;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context) {
    final scope = SettingsPaneScope.of(context);
    final PreferredSizeWidget appBar;

    if (scope != null && scope.embedded) {
      final paneLeading =
          leading ??
          ((scope.showBackButton ||
                  (ModalRoute.of(context)?.impliesAppBarDismissal ?? false))
              ? BackButton(onPressed: scope.onBack)
              : null);
      appBar = AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        toolbarHeight: 64,
        titleSpacing: paneLeading == null
            ? 24
            : NavigationToolbar.kMiddleSpacing,
        leading: paneLeading,
        title: title,
        titleTextStyle: Theme.of(context).textTheme.headlineSmall,
        actions: actions,
      );
    } else {
      appBar = SysAppBar(
        title: title,
        actions: actions,
        leading:
            leading ??
            (scope == null ? null : BackButton(onPressed: scope.onBack)),
      );
    }

    // Keep routed panes opaque during transitions.
    return Scaffold(
      appBar: appBar,
      body: body,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: bottomNavigationBar,
    );
  }
}
