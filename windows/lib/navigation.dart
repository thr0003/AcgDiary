import 'package:flutter/material.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();
final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// 可选的启动页。顺序即设置页里的展示顺序。
/// 只保留「日记」和「数据库」两个主界面；计划表 / 小组件 / 设置都不是启动页。
/// 时间表已收纳进「小组件」，不再是 tab，故不在此列。
const startupRoutes = <String>[
  '/tab/diary/',
  '/tab/anime/',
];

const defaultStartupRoute = '/tab/diary/';

/// 收敛启动页路由。
///
/// 从 Kazumi 继承下来的设置里，`defaultStartupPage` 可能是
/// `/tab/popular/`、`/tab/collect/`、`/tab/my/` 这类本应用已经删掉的路由，
/// 直接跳过去会落到错误页。这里统一做一次白名单过滤。
String resolveStartupRoute(String? route) {
  if (route == null || route.isEmpty) return defaultStartupRoute;
  final normalized = route.endsWith('/') ? route : '$route/';
  return startupRoutes.contains(normalized) ? normalized : defaultStartupRoute;
}

/// Lets [RouteAware] pages learn they were covered or revealed again.
///
/// Restricted to [PageRoute] on purpose: dialogs and bottom sheets are
/// PopupRoutes, and sitting under one does not make a page hidden.
final rootRouteObserver = RouteObserver<PageRoute<void>>();

final _closedByExternalNavigation = <Route<Object?>>{};

/// Marks [route] to close, not be covered, when a deep link opens a page.
void closeOnExternalNavigation(Route<Object?> route) {
  _closedByExternalNavigation.add(route);
}

void clearExternalNavigationMark(Route<Object?> route) {
  _closedByExternalNavigation.remove(route);
}

/// Pops marked routes and everything above them like the back button, so
/// [PopScope] and local history entries unwind. False if a route vetoes.
bool popForExternalNavigation(NavigatorState navigator) {
  bool hasMarkedRoute() => _closedByExternalNavigation
      .any((route) => route.isActive && route.navigator == navigator);

  var vetoed = false;
  navigator.popUntil((current) {
    if (!hasMarkedRoute()) return true;
    vetoed = current.popDisposition == RoutePopDisposition.doNotPop;
    return vetoed;
  });
  return !vetoed;
}
