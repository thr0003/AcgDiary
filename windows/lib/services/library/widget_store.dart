import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'package:acg_diary/modules/widgets/award_project.dart';
import 'package:acg_diary/modules/widgets/reminder_item.dart';
import 'package:acg_diary/modules/widgets/tier_list_project.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/widgets/widget_cover_service.dart';

/// 小组件的本地库：从夯到拉 / 最佳盘点 / 定时提醒。
///
/// 与 `LibraryStore` 分开：这三个都是「搜索选番、不写数据库档案」的独立数据，
/// 各自一套 box，互不影响。封面按铁律缓存在私有目录，但档案不进数据库。
class WidgetStore extends ChangeNotifier {
  WidgetStore._();

  static final WidgetStore instance = WidgetStore._();

  static const tierBoxName = 'kf_tier_lists';
  static const awardBoxName = 'kf_award_projects';
  static const reminderBoxName = 'kf_reminders';

  Box<TierListProject>? _tierBox;
  Box<AwardProject>? _awardBox;
  Box<ReminderItem>? _reminderBox;

  final Map<String, TierListProject> _tiers = {};
  final Map<String, AwardProject> _awards = {};
  final Map<String, ReminderItem> _reminders = {};

  bool _initialized = false;

  /// 正在补封面缓存的哪一半，防重入（两个页面可能同时触发，各管一半）。
  bool _healingTiers = false;
  bool _healingAwards = false;

  bool get isReady => _initialized;

  Future<void> init() async {
    if (_initialized) return;
    try {
      if (!Hive.isAdapterRegistered(104)) {
        Hive.registerAdapter(TierListProjectAdapter());
      }
      if (!Hive.isAdapterRegistered(105)) {
        Hive.registerAdapter(AwardProjectAdapter());
      }
      if (!Hive.isAdapterRegistered(106)) {
        Hive.registerAdapter(ReminderItemAdapter());
      }
      _tierBox = await Hive.openBox<TierListProject>(tierBoxName);
      _awardBox = await Hive.openBox<AwardProject>(awardBoxName);
      _reminderBox = await Hive.openBox<ReminderItem>(reminderBoxName);
      _tiers
        ..clear()
        ..addAll({for (final item in _tierBox!.values) item.id: item});
      _awards
        ..clear()
        ..addAll({for (final item in _awardBox!.values) item.id: item});
      _reminders
        ..clear()
        ..addAll({for (final item in _reminderBox!.values) item.id: item});
      _initialized = true;
    } catch (e) {
      KazumiLogger().e('Widgets: 打开小组件库失败', error: e);
      _initialized = true;
    }
    notifyListeners();
  }

  // -------------------------------------------------------- 封面缓存自愈

  /// 补齐「路径落空」的封面缓存。
  ///
  /// 换机、清缓存、或者从另一台机器导入数据之后，数据里存着的旧绝对路径会一直
  /// 失效：每次打开页面都只能临时联网拉一张，缓存永远命中不了。这里在进入从夯到
  /// 拉 / 最佳盘点时静默修一次——文件不在、但有网络地址的，重新缓存一份并把新
  /// 路径写回；下载失败保持原样，下次再试。已经正常的条目直接跳过，反复跑无副作用。
  Future<void> healMissingCovers({
    bool tiers = true,
    bool awards = true,
  }) async {
    if (!_initialized) return;
    // 两半各自防重入：从夯到拉跑到一半时进最佳盘点，不能把后者直接挡掉。
    final runTiers = tiers && !_healingTiers;
    final runAwards = awards && !_healingAwards;
    if (!runTiers && !runAwards) return;
    if (runTiers) _healingTiers = true;
    if (runAwards) _healingAwards = true;
    // 同一次补图里同一张图只下一次（同一部番常出现在多个档位 / 奖项里）。
    final memo = <String, String>{};
    var healed = 0;
    try {
      if (runTiers) {
        for (final project in _tiers.values.toList()) {
          var dirty = false;
          final groups = <TierGroup>[];
          for (final group in project.tiers) {
            var groupDirty = false;
            final items = <TierItem>[];
            for (final item in group.items) {
              final healedItem = await _healTierItem(item, memo);
              if (!identical(healedItem, item)) {
                groupDirty = true;
                healed++;
              }
              items.add(healedItem);
            }
            if (groupDirty) dirty = true;
            groups.add(groupDirty ? group.copyWith(items: items) : group);
          }
          final pool = <TierItem>[];
          for (final item in project.pool) {
            final healedItem = await _healTierItem(item, memo);
            if (!identical(healedItem, item)) {
              dirty = true;
              healed++;
            }
            pool.add(healedItem);
          }
          if (!dirty) continue;
          final saved = project.copyWith(tiers: groups, pool: pool);
          _tiers[saved.id] = saved;
          try {
            await _tierBox?.put(saved.id, saved);
          } catch (e) {
            KazumiLogger().e('Widgets: 回写从夯到拉封面路径失败', error: e);
          }
          notifyListeners();
        }
      }
      if (runAwards) {
        for (final project in _awards.values.toList()) {
          var dirty = false;
          final list = <AwardItem>[];
          for (final award in project.awards) {
            final healedAward = await _healAwardItem(award, memo);
            if (!identical(healedAward, award)) {
              dirty = true;
              healed++;
            }
            list.add(healedAward);
          }
          if (!dirty) continue;
          final saved = project.copyWith(awards: list);
          _awards[saved.id] = saved;
          try {
            await _awardBox?.put(saved.id, saved);
          } catch (e) {
            KazumiLogger().e('Widgets: 回写最佳盘点封面路径失败', error: e);
          }
          notifyListeners();
        }
      }
      if (healed > 0) {
        KazumiLogger().i('Widgets: 补齐 $healed 条封面缓存');
      }
    } finally {
      if (runTiers) _healingTiers = false;
      if (runAwards) _healingAwards = false;
    }
  }

  Future<TierItem> _healTierItem(
    TierItem item,
    Map<String, String> memo,
  ) async {
    final url = item.imageUrl.trim();
    if (url.isEmpty) return item;
    final path = item.imagePath.trim();
    if (path.isNotEmpty && await File(path).exists()) return item;
    final cached = memo[url] ??
        await WidgetCoverService.cacheRemote(url, prefix: 'tier');
    if (cached.isEmpty) return item;
    memo[url] = cached;
    return item.copyWith(imagePath: cached);
  }

  Future<AwardItem> _healAwardItem(
    AwardItem award,
    Map<String, String> memo,
  ) async {
    final url = award.coverUrl.trim();
    if (url.isEmpty) return award;
    final path = award.coverPath.trim();
    if (path.isNotEmpty && await File(path).exists()) return award;
    final cached = memo[url] ??
        await WidgetCoverService.cacheRemote(url, prefix: 'award');
    if (cached.isEmpty) return award;
    memo[url] = cached;
    return award.copyWith(coverPath: cached);
  }

  int _maxOrder(Iterable<int> values) {
    var max = 0;
    for (final value in values) {
      if (value > max) max = value;
    }
    return max;
  }

  // ------------------------------------------------------------ 从夯到拉

  List<TierListProject> get allTierLists {
    final list = _tiers.values.toList()
      ..sort((a, b) {
        final byOrder = b.sortOrder.compareTo(a.sortOrder);
        if (byOrder != 0) return byOrder;
        return b.createdAt.compareTo(a.createdAt);
      });
    return list;
  }

  TierListProject? tierListById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _tiers[id];
  }

  Future<TierListProject> createTierList(String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final project = TierListProject.fresh(
      id: 'tierlist-$now',
      name: name.trim(),
      now: now,
      sortOrder: _maxOrder(_tiers.values.map((item) => item.sortOrder)) + 1,
    );
    _tiers[project.id] = project;
    try {
      await _tierBox?.put(project.id, project);
    } catch (e) {
      KazumiLogger().e('Widgets: 新建从夯到拉失败', error: e);
    }
    notifyListeners();
    return project;
  }

  Future<void> saveTierList(TierListProject project) async {
    final saved = project.copyWith(
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _tiers[saved.id] = saved;
    try {
      await _tierBox?.put(saved.id, saved);
    } catch (e) {
      KazumiLogger().e('Widgets: 保存从夯到拉失败', error: e);
    }
    notifyListeners();
  }

  Future<void> renameTierList(String id, String name) async {
    final project = _tiers[id];
    if (project == null) return;
    await saveTierList(
      project.copyWith(name: name.trim(), updatedAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  Future<void> deleteTierList(String id) async {
    if (!_tiers.containsKey(id)) return;
    _tiers.remove(id);
    try {
      await _tierBox?.delete(id);
    } catch (e) {
      KazumiLogger().e('Widgets: 删除从夯到拉失败', error: e);
    }
    notifyListeners();
  }

  Future<void> reorderTierLists(List<String> idsInDisplayOrder) async {
    final total = idsInDisplayOrder.length;
    final changed = <TierListProject>[];
    for (var i = 0; i < total; i++) {
      final project = _tiers[idsInDisplayOrder[i]];
      if (project == null) continue;
      final order = total - i;
      if (project.sortOrder == order) continue;
      final updated = project.copyWith(sortOrder: order);
      _tiers[updated.id] = updated;
      changed.add(updated);
    }
    for (final project in changed) {
      try {
        await _tierBox?.put(project.id, project);
      } catch (e) {
        KazumiLogger().e('Widgets: 保存从夯到拉排序失败', error: e);
      }
    }
    if (changed.isNotEmpty) notifyListeners();
  }

  // ------------------------------------------------------------ 最佳盘点

  List<AwardProject> get allAwardProjects {
    final list = _awards.values.toList()
      ..sort((a, b) {
        final byOrder = b.sortOrder.compareTo(a.sortOrder);
        if (byOrder != 0) return byOrder;
        return b.createdAt.compareTo(a.createdAt);
      });
    return list;
  }

  AwardProject? awardProjectById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _awards[id];
  }

  Future<AwardProject> createAwardProject(String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final project = AwardProject.fresh(
      id: 'awards-$now',
      name: name.trim(),
      now: now,
      sortOrder: _maxOrder(_awards.values.map((item) => item.sortOrder)) + 1,
    );
    _awards[project.id] = project;
    try {
      await _awardBox?.put(project.id, project);
    } catch (e) {
      KazumiLogger().e('Widgets: 新建最佳盘点失败', error: e);
    }
    notifyListeners();
    return project;
  }

  Future<void> saveAwardProject(AwardProject project) async {
    final saved = project.copyWith(
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _awards[saved.id] = saved;
    try {
      await _awardBox?.put(saved.id, saved);
    } catch (e) {
      KazumiLogger().e('Widgets: 保存最佳盘点失败', error: e);
    }
    notifyListeners();
  }

  Future<void> renameAwardProject(String id, String name) async {
    final project = _awards[id];
    if (project == null) return;
    await saveAwardProject(
      project.copyWith(name: name.trim(), updatedAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  Future<void> deleteAwardProject(String id) async {
    if (!_awards.containsKey(id)) return;
    _awards.remove(id);
    try {
      await _awardBox?.delete(id);
    } catch (e) {
      KazumiLogger().e('Widgets: 删除最佳盘点失败', error: e);
    }
    notifyListeners();
  }

  Future<void> reorderAwardProjects(List<String> idsInDisplayOrder) async {
    final total = idsInDisplayOrder.length;
    final changed = <AwardProject>[];
    for (var i = 0; i < total; i++) {
      final project = _awards[idsInDisplayOrder[i]];
      if (project == null) continue;
      final order = total - i;
      if (project.sortOrder == order) continue;
      final updated = project.copyWith(sortOrder: order);
      _awards[updated.id] = updated;
      changed.add(updated);
    }
    for (final project in changed) {
      try {
        await _awardBox?.put(project.id, project);
      } catch (e) {
        KazumiLogger().e('Widgets: 保存最佳盘点排序失败', error: e);
      }
    }
    if (changed.isNotEmpty) notifyListeners();
  }

  // ------------------------------------------------------------ 定时提醒

  /// 按星期几、时刻排序（每日排最前）。
  List<ReminderItem> get allReminders {
    final list = _reminders.values.toList()
      ..sort((a, b) {
        if (a.weekday != b.weekday) return a.weekday.compareTo(b.weekday);
        if (a.hour != b.hour) return a.hour.compareTo(b.hour);
        return a.minute.compareTo(b.minute);
      });
    return list;
  }

  Future<ReminderItem> saveReminder(ReminderItem reminder) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = reminder.copyWith(updatedAt: now);
    _reminders[saved.id] = saved;
    try {
      await _reminderBox?.put(saved.id, saved);
    } catch (e) {
      KazumiLogger().e('Widgets: 保存提醒失败', error: e);
    }
    notifyListeners();
    return saved;
  }

  Future<void> deleteReminder(String id) async {
    if (!_reminders.containsKey(id)) return;
    _reminders.remove(id);
    try {
      await _reminderBox?.delete(id);
    } catch (e) {
      KazumiLogger().e('Widgets: 删除提醒失败', error: e);
    }
    notifyListeners();
  }

  Future<void> markReminderFired(String id, String firedKey) async {
    final reminder = _reminders[id];
    if (reminder == null) return;
    final saved = reminder.copyWith(lastFiredKey: firedKey);
    _reminders[saved.id] = saved;
    try {
      await _reminderBox?.put(saved.id, saved);
    } catch (e) {
      KazumiLogger().e('Widgets: 记录提醒触发失败', error: e);
    }
  }

  // ------------------------------------------------------------ 备份 / 同步

  /// 小组件备份数据：三类项目各自展开成 JSON 数组。
  Map<String, dynamic> exportBackupMap() => {
        'tierLists': allTierLists.map((item) => item.toBackupJson()).toList(),
        'awardProjects':
            allAwardProjects.map((item) => item.toBackupJson()).toList(),
        'reminders': allReminders.map((item) => item.toJson()).toList(),
      };

  /// 把备份里的小组件按 id + updatedAt 合并（后改的胜出）。返回合并条数。
  Future<int> mergeBackupMap(Map<String, dynamic> data) async {
    var changed = 0;

    final tiersRaw = data['tierLists'];
    if (tiersRaw is List) {
      for (final item in tiersRaw) {
        if (item is! Map) continue;
        final incoming = TierListProject.fromBackupJson(
          Map<String, dynamic>.from(item),
        );
        if (incoming.id.isEmpty) continue;
        final local = _tiers[incoming.id];
        // 时间戳和内容都没变就不算变更（导入自己的备份应当「无事发生」）。
        if (local != null &&
            incoming.updatedAt == local.updatedAt &&
            local.toBackupJson().toString() ==
                incoming.toBackupJson().toString()) {
          continue;
        }
        if (local == null || incoming.updatedAt >= local.updatedAt) {
          _tiers[incoming.id] = incoming;
          try {
            await _tierBox?.put(incoming.id, incoming);
          } catch (e) {
            KazumiLogger().e('Widgets: 合并从夯到拉失败', error: e);
          }
          changed++;
        }
      }
    }

    final awardsRaw = data['awardProjects'];
    if (awardsRaw is List) {
      for (final item in awardsRaw) {
        if (item is! Map) continue;
        final incoming = AwardProject.fromBackupJson(
          Map<String, dynamic>.from(item),
        );
        if (incoming.id.isEmpty) continue;
        final local = _awards[incoming.id];
        if (local != null &&
            incoming.updatedAt == local.updatedAt &&
            local.toBackupJson().toString() ==
                incoming.toBackupJson().toString()) {
          continue;
        }
        if (local == null || incoming.updatedAt >= local.updatedAt) {
          _awards[incoming.id] = incoming;
          try {
            await _awardBox?.put(incoming.id, incoming);
          } catch (e) {
            KazumiLogger().e('Widgets: 合并最佳盘点失败', error: e);
          }
          changed++;
        }
      }
    }

    final remindersRaw = data['reminders'];
    if (remindersRaw is List) {
      for (final item in remindersRaw) {
        if (item is! Map) continue;
        final incoming = ReminderItem.fromJson(Map<String, dynamic>.from(item));
        if (incoming.id.isEmpty) continue;
        final local = _reminders[incoming.id];
        // 「今天这条弹过没」是设备本地运行状态，远端那份不覆盖本机。
        final merged = incoming.copyWith(
          lastFiredKey: local?.lastFiredKey ?? incoming.lastFiredKey,
        );
        if (local != null &&
            merged.updatedAt == local.updatedAt &&
            local.toJson().toString() == merged.toJson().toString()) {
          continue;
        }
        if (local == null || merged.updatedAt >= local.updatedAt) {
          _reminders[merged.id] = merged;
          try {
            await _reminderBox?.put(merged.id, merged);
          } catch (e) {
            KazumiLogger().e('Widgets: 合并提醒失败', error: e);
          }
          changed++;
        }
      }
    }

    if (changed > 0) notifyListeners();
    return changed;
  }

  /// 用备份数据**整份替换**三类小组件（先清空再灌），返回写入条数。
  ///
  /// 与 [mergeBackupMap] 的差别跟 `LibraryStore.replaceAll` 一样：本地多出来的
  /// 项目会被删掉。WebDAV 同步「以云端为准」时用它。
  ///
  /// 提醒的 `lastFiredKey` 是**本机运行状态**，不跟着云端走：由调用方在替换后
  /// 按 id 回灌（见 `KanfanSync`），这里只管数据本身。
  Future<int> replaceBackupMap(Map<String, dynamic> data) async {
    final tiers = <String, TierListProject>{};
    final tiersRaw = data['tierLists'];
    if (tiersRaw is List) {
      for (final item in tiersRaw) {
        if (item is! Map) continue;
        final project = TierListProject.fromBackupJson(
          Map<String, dynamic>.from(item),
        );
        if (project.id.isEmpty) continue;
        tiers[project.id] = project;
      }
    }

    final awards = <String, AwardProject>{};
    final awardsRaw = data['awardProjects'];
    if (awardsRaw is List) {
      for (final item in awardsRaw) {
        if (item is! Map) continue;
        final project = AwardProject.fromBackupJson(
          Map<String, dynamic>.from(item),
        );
        if (project.id.isEmpty) continue;
        awards[project.id] = project;
      }
    }

    final reminders = <String, ReminderItem>{};
    final remindersRaw = data['reminders'];
    if (remindersRaw is List) {
      for (final item in remindersRaw) {
        if (item is! Map) continue;
        final reminder = ReminderItem.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (reminder.id.isEmpty) continue;
        reminders[reminder.id] = reminder;
      }
    }

    try {
      await _tierBox?.clear();
      if (tiers.isNotEmpty) await _tierBox?.putAll(tiers);
      await _awardBox?.clear();
      if (awards.isNotEmpty) await _awardBox?.putAll(awards);
      await _reminderBox?.clear();
      if (reminders.isNotEmpty) await _reminderBox?.putAll(reminders);
    } catch (e) {
      KazumiLogger().e('Widgets: 整份替换写盘失败', error: e);
    }

    _tiers
      ..clear()
      ..addAll(tiers);
    _awards
      ..clear()
      ..addAll(awards);
    _reminders
      ..clear()
      ..addAll(reminders);
    notifyListeners();
    KazumiLogger().i(
      'Widgets: 已整份替换为 ${tiers.length} 个从夯到拉 / '
      '${awards.length} 个盘点 / ${reminders.length} 条提醒',
    );
    return tiers.length + awards.length + reminders.length;
  }
}
