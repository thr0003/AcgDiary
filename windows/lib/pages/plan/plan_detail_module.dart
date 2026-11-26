import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/plan/plan_detail_page.dart';

/// 计划详情是二级页面：挂在根级路由上，整页覆盖导航壳，
/// 所以进入后底栏 / 侧栏都不显示，并且走 pageTransitionsTheme2024 的转场。
final planDetailModule = createModule(
  path: '/planDetail',
  register: (c) {
    c.route(
      '/:planId',
      child: (context, state) => PlanDetailPage(planId: state['planId'] ?? ''),
    );
  },
);
