import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/route_error_page.dart';

/// 番剧详情放在根级路由：从番剧页、搜索结果、日记页都能直接打开。
final animeDetailModule = createModule(
  path: '/animeDetail',
  register: (c) {
    c.route(
      '/',
      child: (context, state) {
        final args = state.arguments;
        if (args is! AnimeDetailArgs) {
          return const RouteErrorPage(message: '番剧参数无效，请返回后重试。');
        }
        return AnimeDetailPage(entryKey: args.key);
      },
    );
  },
);
