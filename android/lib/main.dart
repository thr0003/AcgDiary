import 'dart:io';
import 'package:flutter/material.dart';
import 'package:acg_diary/app_module.dart';
import 'package:acg_diary/app_widget.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/settings/theme_provider.dart';
import 'package:acg_diary/services/deep_links/app_deep_links.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:acg_diary/services/network/metered_network_service.dart';
import 'package:acg_diary/services/network/ech_http_licenses.dart';
import 'package:acg_diary/services/network/proxy_manager.dart';
import 'package:acg_diary/services/network/system_proxy_service.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'package:acg_diary/pages/error/storage_error_page.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:acg_diary/utils/device.dart';
import 'package:acg_diary/services/platform/desktop_window_config.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/navigation.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDeepLinks().start();
  registerEchHttpLicenses();
  if (Platform.isAndroid || Platform.isIOS) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      statusBarColor: Colors.transparent,
    ));
  }

  try {
    await AppPaths.migrateLegacyData();
    await Hive.initFlutter(await AppPaths.hivePath());
    await GStorage.init();
  } catch (e) {
    debugPrint('Storage initialization failed: $e');

    if (isDesktop()) {
      await windowManager.ensureInitialized();
      windowManager.waitUntilReadyToShow(null, () async {
        // window_manager controls desktop visibility to avoid startup flicker.
        await windowManager.show();
        await windowManager.focus();
      });
    }
    runApp(MaterialApp(
        title: '初始化失败',
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [
          Locale.fromSubtags(
              languageCode: 'zh', scriptCode: 'Hans', countryCode: "CN")
        ],
        locale: const Locale.fromSubtags(
            languageCode: 'zh', scriptCode: 'Hans', countryCode: "CN"),
        builder: (context, child) {
          return const StorageErrorPage();
        }));
    return;
  }
  final showWindowButton = DesktopWindowConfig.showWindowButton;
  if (isDesktop()) {
    await windowManager.ensureInitialized();
    final lowResolution = await isLowResolution();
    final windowOptions = WindowOptions(
      size: lowResolution ? const Size(840, 600) : const Size(1280, 860),
      center: true,
      skipTaskbar: false,
      // macOS embeds native buttons in the Flutter view.
      titleBarStyle: (Platform.isMacOS || !showWindowButton)
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal,
      windowButtonVisibility: showWindowButton,
      title: '看番日记',
    );
    // Hidden title bar resizes twice here; a frame rasterized in between can
    // pin the Windows swap chain to a stale size, stretching every later frame.
    if (Platform.isWindows) WidgetsBinding.instance.deferFirstFrame();
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      if (Platform.isWindows) WidgetsBinding.instance.allowFirstFrame();
      // window_manager controls desktop visibility to avoid startup flicker.
      await windowManager.show();
      await windowManager.focus();
    });
  }
  if (Platform.isWindows) {
    SystemProxyService.init();
  }
  await MeteredNetworkService.refresh();
  ProxyManager.applyProxy();
  runApp(
    ModularApp(
      module: appModule,
      navigatorKey: rootNavigatorKey,
      navigatorObservers: [KazumiDialog.observer, rootRouteObserver],
      defaultTransition: TransitionType.material,
      provide: (scoped) {
        scoped.addChangeNotifier<ThemeProvider>(ThemeProvider.new);
      },
      child: const AppWidget(),
    ),
  );
}
