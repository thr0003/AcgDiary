import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/plan/plan_page.dart';

/// 计划表是一级页面（底栏 / 侧栏的一项）。
/// 计划详情是二级页面，见 `plan_detail_module.dart`（根级路由）。
final planModule = createModule(
  path: '/plan',
  register: (c) {
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) => const PlanPage(),
    );
  },
);
