import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/pages/timeline/timeline_controller.dart';
import 'package:acg_diary/pages/timeline/timeline_page.dart';
import 'package:acg_diary/pages/widgets/award_edit_page.dart';
import 'package:acg_diary/pages/widgets/award_list_page.dart';
import 'package:acg_diary/pages/widgets/award_poster_page.dart';
import 'package:acg_diary/pages/widgets/reminders_page.dart';
import 'package:acg_diary/pages/widgets/tier_edit_page.dart';
import 'package:acg_diary/pages/widgets/tier_list_page.dart';
import 'package:acg_diary/pages/widgets/yearbook_page.dart';

/// 小组件聚合页（一级页面）点进去的都是二级 / 三级页面。
/// 它们全部挂在根级路由上：整页覆盖导航壳（不显示底栏与侧栏），并带转场动画。

final yearbookModule = createModule(
  path: '/yearbook',
  register: (c) {
    c.route('/', child: (context, state) => const YearbookPage());
  },
);

final widgetTimelineModule = createModule(
  path: '/timeline',
  register: (c) {
    c.route(
      '/',
      child: (context, state) =>
          TimelinePage(controller: inject<TimelineController>()),
    );
  },
);

final remindersModule = createModule(
  path: '/reminders',
  register: (c) {
    c.route('/', child: (context, state) => const RemindersPage());
  },
);

final tierModule = createModule(
  path: '/tier',
  register: (c) {
    c
      ..route('/', child: (context, state) => const TierListPage())
      ..route(
        '/:id',
        child: (context, state) => TierEditPage(projectId: state['id'] ?? ''),
      );
  },
);

final awardsModule = createModule(
  path: '/awards',
  register: (c) {
    c
      ..route('/', child: (context, state) => const AwardListPage())
      ..route(
        '/:id',
        child: (context, state) =>
            AwardEditPage(projectId: state['id'] ?? ''),
      )
      ..route(
        '/:id/poster',
        child: (context, state) =>
            AwardPosterPage(projectId: state['id'] ?? ''),
      );
  },
);
