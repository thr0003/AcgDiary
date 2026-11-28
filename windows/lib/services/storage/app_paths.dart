import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 应用数据目录的唯一来源。
///
/// 为什么不用 path_provider 直接当数据目录：Windows 上它返回
/// `%APPDATA%\<CompanyName>\<ProductName>`，这两个值来自 exe 的版本信息资源
/// （`windows/runner/Runner.rc`）。一旦改品牌名或 exe 名，目录就跟着变，
/// 用户会看到「数据全部消失」。
///
/// 更糟的是 Kazumi 原仓库里这两个值是 `com.example` / `kazumi`，早期 fork
/// 没改，于是和用户装的 Kazumi 原版落在**同一个目录**，两边互相覆盖。
///
/// 所以这里在 Windows 上把根目录固定为 `%APPDATA%\AcgDiary`，与 exe 元信息
/// 彻底解耦；首次启动还会把已知旧目录里的收藏数据搬过来。
class AppPaths {
  AppPaths._();

  /// 数据根目录名，写死。改品牌名不需要动它。
  static const String folderName = 'AcgDiary';

  /// 历史数据目录（相对 %APPDATA%），按优先级从新到旧。
  /// 每一项是 CompanyName / ProductName 两段。
  static const List<List<String>> _legacyDirs = <List<String>>[
    <String>['com.acgdiary', 'AcgDiary'],
    <String>['com.example', 'AcgDiary'],
    <String>['com.example', 'kazumi'],
    <String>['com.predidit.kazumi', 'kazumi'],
    <String>['Predidit', 'Kazumi'],
  ];

  /// 需要搬迁的 Hive 盒子。番剧/日记是本项目新加的，不存在旧数据。
  static const List<String> _migrateBoxes = <String>[
    'collectibles',
    'collectchanges',
    'setting',
  ];

  /// 「删除全部数据」之后写下的一次性标记：下次启动不要再把旧 Kazumi 目录
  /// 的收藏 / 设置搬进来，否则刚清空的应用会立刻被旧数据填回去。
  static const String _noLegacyMigrationMarker = '.no_legacy_migration';

  static String? _cachedSupportPath;

  /// 应用数据根目录（数据库、日志、同步缓存都放这里）。
  static Future<String> supportPath() async {
    final cached = _cachedSupportPath;
    if (cached != null) return cached;

    String path;
    final appData = Platform.isWindows ? Platform.environment['APPDATA'] : null;
    if (appData != null && appData.isNotEmpty) {
      path = '$appData${Platform.pathSeparator}$folderName';
    } else {
      // 非 Windows（Android/iOS/macOS/Linux）沿用系统给的沙盒目录。
      path = (await getApplicationSupportDirectory()).path;
    }

    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedSupportPath = path;
    return path;
  }

  /// Hive 数据目录。
  static Future<String> hivePath() async {
    final path = '${await supportPath()}${Platform.pathSeparator}hive';
    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return path;
  }

  /// 打开 Hive 之前调用：把旧目录里的收藏/设置搬到当前目录。
  ///
  /// 只在当前目录「没有追番数据」时动手，且只拷贝、不移动、不删除原文件。
  /// 多次启动是幂等的。
  static Future<void> migrateLegacyData() async {
    final appData = Platform.isWindows ? Platform.environment['APPDATA'] : null;
    if (appData == null || appData.isEmpty) return;

    final targetHive = await hivePath();
    final marker = File(
      '$targetHive${Platform.pathSeparator}$_noLegacyMigrationMarker',
    );
    if (await marker.exists()) return;

    final targetCollectibles =
        File('$targetHive${Platform.pathSeparator}collectibles.hive');
    if (await _isNonEmpty(targetCollectibles)) {
      return; // 已经有追番数据，不碰
    }

    for (final parts in _legacyDirs) {
      final sourceHive = '$appData${Platform.pathSeparator}'
          '${parts.join(Platform.pathSeparator)}${Platform.pathSeparator}hive';
      final sourceCollectibles =
          File('$sourceHive${Platform.pathSeparator}collectibles.hive');
      if (!await _isNonEmpty(sourceCollectibles)) continue;

      var copied = 0;
      for (final box in _migrateBoxes) {
        final source = File('$sourceHive${Platform.pathSeparator}$box.hive');
        if (!await source.exists() || await source.length() == 0) continue;

        final target = File('$targetHive${Platform.pathSeparator}$box.hive');
        // setting.hive 只有在小到基本是空壳时才覆盖，避免冲掉用户新配置。
        if (await target.exists()) {
          final length = await target.length();
          final replaceable = box == 'setting' ? length < 1024 : length == 0;
          if (!replaceable) continue;
        }
        await source.copy(target.path);
        copied++;
      }

      if (copied > 0) {
        debugPrint('AppPaths: 已从 $sourceHive 搬迁 $copied 个数据文件');
        try {
          await File('$targetHive${Platform.pathSeparator}MIGRATED_FROM.txt')
              .writeAsString(sourceHive);
        } catch (_) {}
      }
      return;
    }
  }

  /// 「删除全部数据」之后调用：阻止下次启动再把旧 Kazumi 目录的数据搬进来。
  ///
  /// 只写一个空标记文件，不含任何用户数据；写失败也无所谓（最坏是旧收藏
  /// 被搬一次，用户可以在应用里再删）。
  static Future<void> suppressLegacyMigration() async {
    try {
      final hive = await hivePath();
      await File('$hive${Platform.pathSeparator}$_noLegacyMigrationMarker')
          .writeAsString(DateTime.now().toIso8601String());
    } catch (_) {}
  }

  static Future<bool> _isNonEmpty(File file) async {
    if (!await file.exists()) return false;
    return await file.length() > 0;
  }
}
