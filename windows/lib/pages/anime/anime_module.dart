import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/pages/anime/anime_page.dart';

final animeModule = createModule(
  path: '/anime',
  register: (c) {
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) => const AnimePage(),
    );
  },
);
