import 'dart:async';
import 'dart:io';
import 'package:hive_ce/hive.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/hive_registrar.g.dart';
import 'package:acg_diary/modules/collect/collect_module.dart';
import 'package:acg_diary/modules/collect/collect_change_module.dart';
import 'package:acg_diary/modules/collect/collect_sync_merger.dart';
import 'package:acg_diary/modules/search/search_history_module.dart';

import 'package:acg_diary/services/storage/settings_keys.dart';
export 'package:acg_diary/services/storage/settings_keys.dart';

class GStorage {
  /// Don't use favorites box, it's replaced by collectibles.
  static late Box<BangumiItem> favorites;
  static late Box<CollectedBangumi> collectibles;
  static late Box<CollectedBangumiChange> collectChanges;
  static late Box<SearchHistory> searchHistory;
  static late final Box<dynamic> _setting;

  /// Hive directory path, initialized during init()
  static String? _hivePath;

  /// Queue to serialize write operations
  static Future<void> _collectChangesWriteQueue = Future.value();

  /// Next ID
  static int _nextCollectChangeId = 0;

  /// Flag to indicate if the next ID has initialized
  static bool _collectChangeIdInitialized = false;

  /// Ensure collect-related write sequentially
  static Future<T> _runCollectChangesWriteExclusive<T>(
    Future<T> Function() action,
  ) {
    final completer = Completer<T>();
    final previousWrite = _collectChangesWriteQueue;

    _collectChangesWriteQueue = (() async {
      try {
        await previousWrite;
      } catch (_) {}

      try {
        completer.complete(await action());
      } catch (e, stackTrace) {
        completer.completeError(e, stackTrace);
      }
    })();

    return completer.future;
  }

  /// init id generator
  static void _initializeNextCollectChangeIdLocked() {
    if (_collectChangeIdInitialized) {
      return;
    }

    var maxExistingId = 0;
    for (final key in collectChanges.keys) {
      if (key is int && key > maxExistingId) {
        maxExistingId = key;
      }
    }

    _nextCollectChangeId = maxExistingId;
    _collectChangeIdInitialized = true;
  }

  /// Generate id for collect change
  static int _generateCollectChangeIdLocked() {
    _initializeNextCollectChangeIdLocked();

    final currentSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // Ensure ID is greater than any existing ID, or equal to current timestamp.
    var nextId = _nextCollectChangeId < currentSeconds
        ? currentSeconds
        : _nextCollectChangeId + 1;
    while (collectChanges.containsKey(nextId)) {
      nextId++;
    }
    _nextCollectChangeId = nextId;
    return nextId;
  }

  /// Append a new collect change
  static Future<CollectedBangumiChange> appendCollectChange({
    required int bangumiId,
    required int action,
    required int type,
    int? timestamp,
  }) {
    return _runCollectChangesWriteExclusive(() async {
      final change = CollectedBangumiChange(
        _generateCollectChangeIdLocked(),
        bangumiId,
        action,
        type,
        timestamp ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000),
      );
      await collectChanges.put(change.id, change);
      await collectChanges.flush();
      return change;
    });
  }

  /// Update an existing collect change
  static Future<void> putCollectChange(CollectedBangumiChange change) {
    return _runCollectChangesWriteExclusive(() async {
      _initializeNextCollectChangeIdLocked();
      if (change.id > _nextCollectChangeId) {
        _nextCollectChangeId = change.id;
      }
      await collectChanges.put(change.id, change);
      await collectChanges.flush();
    });
  }

  /// Put a collectible using the same write queue
  static Future<void> putCollectible(CollectedBangumi collectible) {
    return _runCollectChangesWriteExclusive(() async {
      await collectibles.put(collectible.bangumiItem.id, collectible);
      await collectibles.flush();
    });
  }

  /// Delete a collectible using the shared collect write queue.
  static Future<void> deleteCollectible(int bangumiId) {
    return _runCollectChangesWriteExclusive(() async {
      await collectibles.delete(bangumiId);
      await collectibles.flush();
    });
  }

  static Future init() async {
    _hivePath = await AppPaths.hivePath();

    Hive.registerAdapters();

    // Open each box with automatic recovery on corruption
    favorites = await _openBoxSafe<BangumiItem>('favorites');
    collectibles = await _openBoxSafe<CollectedBangumi>('collectibles');
    _setting = await _openBoxSafe<dynamic>('setting');
    // 「显示评分」开关已移除，把历史关闭状态恢复成显示。
    if (_setting.get('showRating') == false) {
      await _setting.put('showRating', true);
    }
    collectChanges = await _openBoxSafe<CollectedBangumiChange>(
      'collectchanges',
    );
    searchHistory = await _openBoxSafe<SearchHistory>('searchhistory');
  }

  /// 打开盒子，失败时把旧文件「隔离」而不是删除，再建一个空盒子。
  ///
  /// 以前这里直接 delete：一旦某个盒子因为版本差异读不出来，用户的追番
  /// 数据会被静默抹掉。现在改成重命名保留，用户至少还能拿文件去恢复。
  static Future<Box<T>> _openBoxSafe<T>(String boxName) async {
    try {
      return await Hive.openBox<T>(boxName);
    } catch (e) {
      KazumiLogger().e(
        'GStorage: Box "$boxName" corrupted, attempting recovery',
        error: e,
      );

      await _quarantineBoxFiles(boxName);

      // Try to open again (will create a new empty box)
      try {
        final box = await Hive.openBox<T>(boxName);
        KazumiLogger().i(
          'GStorage: Box "$boxName" reopened empty (旧文件已保留在 hive 目录)',
        );
        return box;
      } catch (e2) {
        KazumiLogger().e(
          'GStorage: Failed to recover box "$boxName"',
          error: e2,
        );
        rethrow;
      }
    }
  }

  /// 把读不出来的盒子文件改名留存，不删除。
  static Future<void> _quarantineBoxFiles(String boxName) async {
    final hivePath = _hivePath;
    if (hivePath == null) return;

    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (final suffix in const ['.hive', '.lock']) {
      final file = File('$hivePath/$boxName$suffix');
      if (!await file.exists()) continue;
      try {
        final target = '$hivePath/$boxName.corrupted-$stamp$suffix';
        await file.rename(target);
        KazumiLogger().w('GStorage: 已隔离盒子文件 $boxName$suffix -> $target');
      } catch (e) {
        KazumiLogger().e('GStorage: 隔离盒子文件失败 "$boxName$suffix"', error: e);
      }
    }
  }

  static Future<void> backupBox(String boxName, String backupFilePath) async {
    final hiveDir = await AppPaths.hivePath();
    final hiveBoxFile = File('$hiveDir/$boxName.hive');
    if (await hiveBoxFile.exists()) {
      await hiveBoxFile.copy(backupFilePath);
      KazumiLogger().i('GStorage: backup success: $backupFilePath');
    } else {
      KazumiLogger().w('GStorage: Hive box does not exist: $boxName');
    }
  }

  static Future<void> restoreCollectibles(String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox = await Hive.openBox(
      'tempCollectiblesBox',
      bytes: backupContent,
    );
    final tempBoxItems = tempBox.toMap().entries;
    KazumiLogger().i(
      'Storage: restoring collectibles. tempCollectiblesBox length ${tempBoxItems.length}',
    );

    await collectibles.clear();
    for (var tempBoxItem in tempBoxItems) {
      await collectibles.put(tempBoxItem.key, tempBoxItem.value);
    }
    await tempBox.close();
  }

  static Future<List<CollectedBangumi>> getCollectiblesFromFile(
    String backupFilePath,
  ) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox = await Hive.openBox(
      'tempCollectiblesBox',
      bytes: backupContent,
    );
    final tempBoxItems = tempBox.toMap().entries;
    KazumiLogger().i(
      'Storage: get collectibles from file. tempCollectiblesBox length ${tempBoxItems.length}',
    );

    final List<CollectedBangumi> collectibles = [];
    for (var tempBoxItem in tempBoxItems) {
      collectibles.add(tempBoxItem.value);
    }
    await tempBox.close();
    return collectibles;
  }

  static Future<List<CollectedBangumiChange>> getCollectChangesFromFile(
    String backupFilePath,
  ) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox = await Hive.openBox(
      'tempCollectChangesBox',
      bytes: backupContent,
    );
    final tempBoxItems = tempBox.toMap().entries;
    KazumiLogger().i(
      'Storage: get collectChanges from file. tempCollectChangesBox length ${tempBoxItems.length}',
    );

    final List<CollectedBangumiChange> collectChanges = [];
    for (var tempBoxItem in tempBoxItems) {
      collectChanges.add(tempBoxItem.value);
    }
    await tempBox.close();
    return collectChanges;
  }

  static Future<void> patchCollectibles(
    List<CollectedBangumi> remoteCollectibles,
    List<CollectedBangumiChange> remoteChanges,
  ) async {
    await _runCollectChangesWriteExclusive(() async {
      final mergeResult = CollectSyncMerger.mergeWebDav(
        localCollectibles: collectibles.values.toList(),
        localChanges: collectChanges.values.toList(),
        remoteCollectibles: remoteCollectibles,
        remoteChanges: remoteChanges,
      );

      // Update local storage
      await collectibles.clear();
      for (var collect in mergeResult.collectibles) {
        await collectibles.put(collect.bangumiItem.id, collect);
      }
      await collectibles.flush();

      await collectChanges.clear();
      for (var change in mergeResult.changes) {
        await collectChanges.put(change.id, change);
      }
      await collectChanges.flush();

      _collectChangeIdInitialized = false;
      _initializeNextCollectChangeIdLocked();
    });
  }

  static T getSetting<T>(
    SettingKey<T> key, {
    SettingContext context = const SettingContext(),
  }) {
    final defaultValue = key.resolveDefault(context);
    final storedValue = _setting.get(key.name);
    if (storedValue is T) {
      return storedValue;
    }
    return defaultValue;
  }

  static Future<void> putSetting<T>(SettingKey<T> key, T value) async {
    await _setting.put(key.name, value);
  }

  static Stream<void> watchSettings(Iterable<SettingKey<Object?>> keys) {
    final names = keys.map((key) => key.name).toSet();
    return _setting
        .watch()
        .where((event) => names.contains(event.key))
        .map((_) {});
  }

  static List<String> getStringListSettingByName(
    String key, {
    List<String> defaultValue = const [],
  }) {
    final storedValue = _setting.get(key);
    if (storedValue is List) {
      return storedValue.whereType<String>().toList();
    }
    return defaultValue;
  }

  static Future<void> putStringListSettingByName(
    String key,
    List<String> value,
  ) async {
    await _setting.put(key, value);
  }

  static Future<void> resetSettings(Iterable<SettingKey<Object?>> keys) async {
    await _setting.deleteAll(keys.map((key) => key.name));
    await _setting.flush();
  }

  GStorage._();
}
