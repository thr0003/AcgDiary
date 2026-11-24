class MenuRouteItem {
  const MenuRouteItem({required this.path, this.opensRoot = false});

  final String path;

  /// 为 true 时点击该 tab 直接打开根级页面（设置页是全屏双栏，不套 tab 壳）。
  final bool opensRoot;
}

class MenuRoute {
  const MenuRoute(this.menuList);

  final List<MenuRouteItem> menuList;

  String getPath(int index) => menuList[index].path;

  bool opensRoot(int index) => menuList[index].opensRoot;

  int indexForPath(String path) {
    final index = menuList.indexWhere(
      (item) =>
          path == '/tab${item.path}' ||
          path == '/tab${item.path}/' ||
          path.startsWith('/tab${item.path}/'),
    );
    return index < 0 ? 0 : index;
  }
}

const MenuRoute menu = MenuRoute([
  MenuRouteItem(path: '/diary'),
  MenuRouteItem(path: '/anime'),
  MenuRouteItem(path: '/plan'),
  MenuRouteItem(path: '/timeline'),
  MenuRouteItem(path: '/widgets'),
  MenuRouteItem(path: '/settings', opensRoot: true),
]);
