import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/widget/error_widget.dart';
import 'package:acg_diary/bean/widget/image_preview.dart';
import 'package:acg_diary/pages/add/add_module.dart';
import 'package:acg_diary/pages/anime/anime_detail_module.dart';
import 'package:acg_diary/pages/anime/anime_module.dart';
import 'package:acg_diary/pages/diary/diary_detail_module.dart';
import 'package:acg_diary/pages/diary/diary_editor_module.dart';
import 'package:acg_diary/pages/diary/diary_module.dart';
import 'package:acg_diary/navigation.dart';
import 'package:acg_diary/pages/index_page.dart';
import 'package:acg_diary/pages/info/info_module.dart';
import 'package:acg_diary/pages/init_page.dart';
import 'package:acg_diary/pages/plan/plan_detail_module.dart';
import 'package:acg_diary/pages/plan/plan_module.dart';
import 'package:acg_diary/pages/route_error_page.dart';
import 'package:acg_diary/pages/search/search_module.dart';
import 'package:acg_diary/pages/settings/settings_module.dart';
import 'package:acg_diary/pages/timeline/timeline_controller.dart';
import 'package:acg_diary/pages/widgets/widgets_module.dart';
import 'package:acg_diary/pages/widgets/widgets_pages_module.dart';
import 'package:acg_diary/services/storage/storage.dart';

final _tabTransition = CustomTransition(
  duration: const Duration(milliseconds: 70),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    return FadeTransition(opacity: animation, child: child);
  },
);

final _imagePreviewTransition = CustomTransition(
  duration: const Duration(milliseconds: 220),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    return FadeTransition(opacity: animation, child: child);
  },
);

final tabModule = createModule(
  path: '/tab',
  register: (c) {
    c
      // Tab state survives tab switches, but is released with the whole shell.
      ..addSingleton<TimelineController>(TimelineController.new)
      ..route(
        '/',
        child: (context, state) => IndexPage(location: state.uri.path),
        transition: _tabTransition,
        children: (sub) {
          sub
            ..route(
              '/',
              guards: [
                (state) => resolveStartupRoute(
                    GStorage.getSetting(SettingsKeys.defaultStartupPage)),
              ],
              child: (context, state) => const SizedBox.shrink(),
            )
            ..module(diaryModule)
            ..module(animeModule)
            ..module(planModule)
            ..module(widgetsModule)
            // 设置也是 tab 之一：挂在壳内，侧栏 / 底栏不会消失。
            ..module(settingsModule);
        },
      );
  },
);

final indexModule = createModule(
  register: (c) {
    c
      ..route(
        '/',
        child: (context, state) => const InitPage(),
        transition: TransitionType.none,
      )
      ..route(
        '/error',
        child: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('看番日记')),
          body: const GeneralErrorWidget(
            title: '初始化失败',
            errMsg: '请重新启动应用后再试。',
          ),
        ),
      )
      ..module(tabModule)
      ..module(addModule)
      ..module(animeDetailModule)
      ..module(diaryEditorModule)
      ..module(diaryDetailModule)
      // 二级及以上页面：根级路由，整页覆盖导航壳（底栏 / 侧栏不显示），带转场动画。
      ..module(planDetailModule)
      ..module(yearbookModule)
      ..module(widgetTimelineModule)
      ..module(remindersModule)
      ..module(tierModule)
      ..module(awardsModule)
      // 手机竖屏的设置子页同样是二级页面，走根级路由整页打开。
      ..module(settingsPagesModule)
      ..route(
        ImageViewer.routePath,
        child: (context, state) {
          final args = state.arguments;
          if (args is! ImageViewerRouteArgs) {
            return const RouteErrorPage(message: '图片预览参数无效，请返回后重试。');
          }
          return ImageViewer(
            imageUrls: args.imageUrls,
            initialIndex: args.initialIndex,
            heroTag: args.heroTag,
          );
        },
        transition: _imagePreviewTransition,
      )
      ..module(infoModule)
      ..module(searchModule);
  },
);
