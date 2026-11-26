import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/diary/diary_detail_page.dart';

/// 日记查看页是二级页面：挂在根级路由上，整页覆盖导航壳，
/// 所以进入后底栏 / 侧栏都不显示，并且走 pageTransitionsTheme2024 的转场。
final diaryDetailModule = createModule(
  path: '/diaryDetail',
  register: (c) {
    c.route(
      '/:diaryId',
      child: (context, state) =>
          DiaryDetailPage(diaryId: state['diaryId'] ?? ''),
    );
  },
);
