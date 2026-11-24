import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/pages/widgets/award_edit_page.dart';
import 'package:acg_diary/pages/widgets/award_list_page.dart';
import 'package:acg_diary/pages/widgets/award_poster_page.dart';
import 'package:acg_diary/pages/widgets/reminders_page.dart';
import 'package:acg_diary/pages/widgets/tier_edit_page.dart';
import 'package:acg_diary/pages/widgets/tier_list_page.dart';
import 'package:acg_diary/pages/widgets/widgets_hub_page.dart';
import 'package:acg_diary/pages/widgets/yearbook_page.dart';

/// 小组件：聚合页 → 年鉴 / 定时提醒（单页）→ 从夯到拉 / 最佳盘点（两级）。
final widgetsModule = createModule(
  path: '/widgets',
  register: (c) {
    c
      ..route(
        '/',
        transition: TransitionType.none,
        child: (context, state) => const WidgetsHubPage(),
      )
      ..route(
        '/yearbook',
        child: (context, state) => const YearbookPage(),
      )
      ..route(
        '/reminders',
        child: (context, state) => const RemindersPage(),
      )
      ..route(
        '/tier',
        child: (context, state) => const TierListPage(),
      )
      ..route(
        '/tier/:id',
        child: (context, state) =>
            TierEditPage(projectId: state['id'] ?? ''),
      )
      ..route(
        '/awards',
        child: (context, state) => const AwardListPage(),
      )
      ..route(
        '/awards/:id',
        child: (context, state) =>
            AwardEditPage(projectId: state['id'] ?? ''),
      )
      ..route(
        '/awards/:id/poster',
        child: (context, state) =>
            AwardPosterPage(projectId: state['id'] ?? ''),
      );
  },
);
