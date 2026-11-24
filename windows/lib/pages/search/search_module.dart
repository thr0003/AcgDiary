import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/search/search_controller.dart';
import 'package:acg_diary/pages/search/search_page.dart';
import 'package:acg_diary/utils/search_parser.dart';

void _provideSearchController(Scoped scoped) {
  scoped.add<SearchPageController>(SearchPageController.new);
}

/// 原版 Kazumi 的完整搜索页（以图搜番已去掉）。
final searchModule = createModule(
  path: '/search',
  register: (c) {
    c
      ..route(
        '/',
        provide: _provideSearchController,
        child: (context, state) => SearchPage(
          controller: context.read<SearchPageController>(),
          initialQuery: state.uri.queryParameters['query'] ?? '',
        ),
      )
      ..route(
        '/:tag',
        provide: _provideSearchController,
        child: (context, state) => SearchPage(
          controller: context.read<SearchPageController>(),
          initialQuery: SearchParser.fromFilterState(SearchFilterState(
              tags: [Uri.decodeComponent(state['tag'] ?? '')])),
        ),
      );
  },
);
