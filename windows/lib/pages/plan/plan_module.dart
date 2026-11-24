import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/plan/plan_detail_page.dart';
import 'package:acg_diary/pages/plan/plan_page.dart';

final planModule = createModule(
  path: '/plan',
  register: (c) {
    c
      ..route(
        '/',
        transition: TransitionType.none,
        child: (context, state) => const PlanPage(),
      )
      ..route(
        '/:planId',
        child: (context, state) =>
            PlanDetailPage(planId: state['planId'] ?? ''),
      );
  },
);
