import 'dart:io';

import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';

/// 把 Kazumi 时期的追番收藏（`collectibles` 盒子）导入成番剧档案。
///
/// 只做一次：新装的看番日记首次启动、且档案库为空时执行。
/// 原 `collectibles` 数据只读不动，导入不会影响原版 Kazumi。
class LegacyCollectImport {
  LegacyCollectImport._();

  static const String _markerName = 'kazumi-import.done';

  /// 返回导入条数；已导入过或无需导入时返回 0。
  static Future<int> runIfNeeded() async {
    final support = await AppPaths.supportPath();
    final marker = File('$support${Platform.pathSeparator}$_markerName');
    if (await marker.exists()) return 0;

    if (LibraryStore.instance.allAnime.isNotEmpty) {
      // 用户已经自己建过档案，不能覆盖。
      await _writeMarker(marker, 'skipped: library not empty');
      return 0;
    }

    var imported = 0;
    try {
      for (final collected in GStorage.collectibles.values) {
        final item = collected.bangumiItem;
        if (item.id <= 0) continue;
        if (LibraryStore.instance.animeByBangumiId(item.id) != null) continue;

        final mapping = _mapType(collected.type);
        final stamp = collected.time.millisecondsSinceEpoch;
        final entry = AnimeEntry.fromBangumi(
          item,
          status: mapping.status,
          source: 'kazumi',
          statusUpdatedAt: stamp,
        ).copyWith(
          createdAt: stamp,
          updatedAt: stamp,
          memory: mapping.note,
        );
        await LibraryStore.instance.saveAnime(entry);
        imported++;
      }
      await LibraryStore.instance.flushAnime();
      KazumiLogger().i('LegacyImport: 从 Kazumi 收藏导入 $imported 部番剧');
    } catch (e) {
      KazumiLogger().e('LegacyImport: 导入失败', error: e);
    }

    await _writeMarker(marker, 'imported: $imported');
    return imported;
  }

  /// Kazumi 的收藏类型 → 番剧档案状态。
  ///
  /// 2026-12-03 起档案也有「搁置」「抛弃」了，五档一一对应，不再往
  /// [AnimeEntry.memory] 里塞备注。注意别拿 Bangumi 的编号套这张表
  /// （Bangumi 是 1 想看 / 2 看过 / 3 在看 / 4 搁置 / 5 抛弃）。
  static ({AnimeStatus status, String note}) _mapType(int type) {
    return switch (type) {
      1 => (status: AnimeStatus.watching, note: ''),
      2 => (status: AnimeStatus.wantToWatch, note: ''),
      3 => (status: AnimeStatus.paused, note: ''),
      4 => (status: AnimeStatus.watched, note: ''),
      5 => (status: AnimeStatus.dropped, note: ''),
      _ => (status: AnimeStatus.wantToWatch, note: ''),
    };
  }

  static Future<void> _writeMarker(File marker, String content) async {
    try {
      await marker.writeAsString(content);
    } catch (_) {
      // 写不了标记文件不影响主流程。
    }
  }
}
