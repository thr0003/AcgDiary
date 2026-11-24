import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/diary/diary_editor_page.dart';
import 'package:acg_diary/pages/route_error_page.dart';

/// 日记编辑页放在根级路由，日记列表与番剧详情都跳这里。
final diaryEditorModule = createModule(
  path: '/diaryEditor',
  register: (c) {
    c.route(
      '/',
      child: (context, state) {
        final args = state.arguments;
        if (args is! DiaryEditorArgs) {
          return const RouteErrorPage(message: '日记参数无效，请返回后重试。');
        }
        return DiaryEditorPage(args: args);
      },
    );
  },
);
