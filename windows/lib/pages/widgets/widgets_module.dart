import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/pages/widgets/widgets_hub_page.dart';

/// 小组件是一级页面（底栏 / 侧栏的一项），只负责聚合页。
/// 它点进去的二级 / 三级页面见 `widgets_pages_module.dart`（根级路由）。
final widgetsModule = createModule(
  path: '/widgets',
  register: (c) {
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) => const WidgetsHubPage(),
    );
  },
);
