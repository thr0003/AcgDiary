import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/diary/diary_page.dart';

final diaryModule = createModule(
  path: '/diary',
  register: (c) {
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) => const DiaryPage(),
    );
  },
);
