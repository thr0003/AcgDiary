import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:acg_diary/services/platform/tray_service.dart';
import 'package:acg_diary/services/storage/app_paths.dart';

/// 「删除全部数据」的唯一实现：把应用恢复成全新安装后的状态。
///
/// 全新安装 = 数据目录不存在。所以这里不逐个清盒子，直接把
/// `%APPDATA%\AcgDiary`（安卓是应用私有目录）整个删掉，Hive 数据、设置、
/// 本地图片、日志、同步缓存一起没。删完必须重启进程：内存里还留着
/// LibraryStore / WidgetStore 的镜像和已关闭的 Box 引用，就地复用只会各处 null。
class AppDataReset {
  AppDataReset._();

  /// 清空全部数据，返回「没删掉」的残留路径（正常为空）。
  ///
  /// 残留基本只会出现在 `logs/`：日志文件偶尔还被系统索引占用。
  /// 交回给界面如实说明，不要在这里谎报「已全部删除」。
  static Future<List<String>> wipeAll() async {
    // 1. 先关盒子。Windows 上只要进程还持有 .hive / .lock，删目录就会失败。
    try {
      await Hive.close();
    } catch (_) {
      // 盒子已经处于关闭状态，忽略。
    }

    // 2. 临时图片缓存在系统临时目录（`libCachedImageData`），不跟着数据目录走。
    //    直接删目录而不用 `emptyCache()`：后者会先把缓存管理器拉起来（建库、开通道），
    //    在「马上要退出」的场景里纯属多余，而且它的异步初始化错误不在 try 的覆盖范围内。
    try {
      final temporary = await getTemporaryDirectory();
      final cache = Directory(p.join(temporary.path, DefaultCacheManager.key));
      if (await cache.exists()) {
        await cache.delete(recursive: true);
      }
    } catch (_) {
      // 清不掉不影响结论：下次启动会按需重新拉图。
    }

    // 3. 删数据目录本身（下次启动 AppPaths 会重新建空目录）。
    final support = Directory(await AppPaths.supportPath());
    return _deleteDirectory(support);
  }

  /// 尽力删除；返回残留路径。
  static Future<List<String>> _deleteDirectory(Directory dir) async {
    const attempts = 3;
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (!await dir.exists()) return const <String>[];
      try {
        await dir.delete(recursive: true);
        return const <String>[];
      } catch (_) {
        // 刚 close 掉的盒子句柄在 Windows 上可能延迟释放，等一下再试。
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      }
    }

    // 还删不掉（典型是日志文件被占用）：逐项删，把失败的记下来。
    final failed = <String>[];
    List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } catch (_) {
      return <String>[dir.path];
    }
    for (final entry in entries) {
      try {
        await entry.delete(recursive: true);
      } catch (_) {
        failed.add(entry.path);
      }
    }
    return failed;
  }

  /// 重启应用。
  ///
  /// 桌面端拉起自身 exe 后退出；安卓 / iOS 没有「自拉起进程」的能力，
  /// 只能把应用关掉，由用户重新点开（数据已经是空的，点开就是全新状态）。
  static Future<void> restart() async {
    try {
      await TrayService.dispose();
    } catch (_) {
      // 托盘没起来过（安卓）或已被销毁，忽略。
    }

    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      try {
        await Process.start(
          Platform.resolvedExecutable,
          const <String>[],
          mode: ProcessStartMode.detached,
        );
      } catch (_) {
        // 拉不起来也不能留在半死状态：下面照样退出，让用户手动重开。
      }
      exit(0);
    }

    await SystemNavigator.pop();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }
}
