import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/add/anime_search_page.dart';

final addModule = createModule(
  path: '/add',
  register: (c) {
    c.route(
      '/search',
      child: (context, state) => AnimeSearchPage(
        // RouteState 上 query 挂在 uri 里（RouteState 没有 queryParams）。
        initialKeyword: state.uri.queryParameters['keyword'],
        initialTag: state.uri.queryParameters['tag'],
      ),
    );
  },
);
