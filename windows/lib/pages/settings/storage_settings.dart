import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/settings/settings_list.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/storage/app_data_reset.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/image_cache_service.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/sync_conflict_report.dart';

class StorageSettingsPage extends StatefulWidget {
  const StorageSettingsPage({super.key});

  @override
  State<StorageSettingsPage> createState() => _StorageSettingsPageState();
}

class _StorageSettingsPageState extends State<StorageSettingsPage> {
  /// 第三次确认要手打这句英文，打不对就不让删（大小写不敏感）。
  static const _wipeKeyword = 'delete';

  final _cache = ImageCacheService();
  late Future<int> _cacheSize = _cache.sizeInBytes();

  /// 有几条同步冲突记录。只用来写入口的副标题，点进去才真正读全量。
  late Future<int> _conflictCount = _loadConflictCount();
  bool _clearing = false;
  bool _wiping = false;
  late bool _localSave = GStorage.getSetting(AppSettings.libraryImageLocalSave);

  void _refreshSize() => setState(() => _cacheSize = _cache.sizeInBytes());

  Future<int> _loadConflictCount() async =>
      (await SyncConflictLog.load()).length;

  void _message(String message) {
    KazumiDialog.showToast(context: context, message: message);
  }

  Future<void> _toggleLocalSave(bool value) async {
    setState(() => _localSave = value);
    await GStorage.putSetting(AppSettings.libraryImageLocalSave, value);
    // 总计口径不变（临时 + 私有），但说明文字要跟着切。
    _refreshSize();
  }

  Future<void> _confirmClear() async {
    if (_clearing) return;
    final confirmed = await KazumiDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.cleaning_services_rounded),
        title: Text(_localSave ? '清除临时图片缓存？' : '清除图片缓存？'),
        content: Text(
          _localSave
              // 开关打开：私有副本是资产，只清临时缓存。
              ? '只清除临时缓存，已保存到本地的封面副本会保留。图片会在下次加载时重新下载。'
              // 开关关闭：连副本一起清，否则留着一堆没人引用的文件。
              : '会清除临时缓存，并删除已保存的封面副本。'
                  '番剧档案、日记和设置不会删除，图片会在下次加载时重新下载。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清除缓存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      // 开关关了就一并清私有副本，并按上面的提示把档案里的引用置空。
      await _cache.clear(includeCoverCopies: !_localSave);
      if (!mounted) return;
      _message(_localSave ? '临时图片缓存已清除' : '图片缓存与封面副本已清除');
      _refreshSize();
    } catch (_) {
      if (mounted) _message('清除失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  String _cacheDescription(AsyncSnapshot<int> snapshot) {
    if (_clearing) return '正在清除…';
    if (snapshot.connectionState != ConnectionState.done) return '正在统计…';
    if (snapshot.hasError) return '统计失败';
    final size = '${(snapshot.requireData / (1024 * 1024)).toStringAsFixed(2)} MB';
    return _localSave
        ? '$size · 临时缓存 + 本地封面副本（只清临时缓存）'
        : '$size · 临时缓存 + 本地封面副本（一并清除）';
  }

  // ------------------------------------------------------ 删除全部数据

  /// 第二次确认里列出会被删掉的东西，让用户看清代价。
  String _dataSummary() {
    final parts = <String>[];
    void add(int count, String unit) {
      if (count > 0) parts.add('$count $unit');
    }

    add(LibraryStore.instance.allAnime.length, '部番剧档案');
    add(LibraryStore.instance.allDiaries.length, '篇日记');
    add(LibraryStore.instance.allPlans.length, '个计划表');
    add(WidgetStore.instance.allTierLists.length, '个从夯到拉');
    add(WidgetStore.instance.allAwardProjects.length, '个最佳盘点');
    add(WidgetStore.instance.allReminders.length, '条定时提醒');

    if (parts.isEmpty) {
      return '当前没有番剧、日记与小组件数据，仍会清空全部设置、本地图片与日志。';
    }
    return '将会删除：${parts.join('、')}';
  }

  Future<void> _confirmWipeAllData() async {
    if (_wiping) return;

    // 第一次：说清「全部都删」。
    final first = await KazumiDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(context).colorScheme.error,
        ),
        title: const Text('删除全部数据？'),
        content: const Text(
          '会删除这台设备上「看番日记」的全部内容：番剧档案、日记、计划表、'
          '小组件、全部设置、本地图片与日志。\n'
          '删除后应用会像刚安装一样，数据无法恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;

    // 第二次：列数量，再问一遍。
    final second = await KazumiDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          Icons.report_gmailerrorred_rounded,
          color: Theme.of(context).colorScheme.error,
        ),
        title: const Text('确认删除这些数据？'),
        content: Text('${_dataSummary()}。\n\n建议先到「数据与备份」导出备份，删除后无法找回。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('我已知晓，继续'),
          ),
        ],
      ),
    );
    if (second != true || !mounted) return;

    // 第三次：手打关键字。
    final third = await _confirmByTyping();
    if (third != true || !mounted) return;

    await _wipeAllData();
  }

  Future<bool?> _confirmByTyping() async {
    final controller = TextEditingController();
    final result = await KazumiDialog.show<bool>(
      context: context,
      clickMaskDismiss: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final matched =
              controller.text.trim().toLowerCase() == _wipeKeyword;
          return AlertDialog(
            icon: Icon(
              Icons.delete_forever_rounded,
              color: Theme.of(context).colorScheme.error,
            ),
            title: const Text('最后一次确认'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('请输入 delete（英文，不区分大小写）以确认，删除后无法撤销。'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.none,
                    decoration: const InputDecoration(hintText: 'delete'),
                    onChanged: (_) => setDialogState(() {}),
                    onSubmitted: (_) {
                      if (matched) Navigator.of(context).pop(true);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: matched ? () => Navigator.of(context).pop(true) : null,
                child: const Text('删除全部数据'),
              ),
            ],
          );
        },
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    return result;
  }

  Future<void> _wipeAllData() async {
    setState(() => _wiping = true);
    List<String> leftovers;
    try {
      leftovers = await AppDataReset.wipeAll();
    } catch (e) {
      if (mounted) {
        setState(() => _wiping = false);
        _message('删除失败：$e');
      }
      return;
    }

    // 清空后立刻写下标记，免得下次启动又把旧 Kazumi 目录的数据搬回来。
    await AppPaths.suppressLegacyMigration();

    if (!mounted) return;
    if (leftovers.isNotEmpty) {
      _message('数据已清空，有 ${leftovers.length} 个文件被占用未删除');
    } else {
      _message('已删除全部数据，正在重新启动…');
    }
    // 等 toast 露一下脸再退出，否则用户看不到任何反馈。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await AppDataReset.restart();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SettingsDetailScaffold(
      title: const Text('存储与日志'),
      body: FutureBuilder<int>(
        future: _cacheSize,
        builder: (context, snapshot) => SettingsList(
          sections: [
            SettingsSection(
              title: const Text('缓存'),
              bottomInfo: const Text(
                '打开「数据库图片本地保存」后，番剧封面在第一次显示时复制一份到本地，'
                '之后离线也能看到，导出时也可以一起打包。关闭则只保留临时缓存。',
              ),
              tiles: [
                SettingsTile.switchTile(
                  leading: Icons.download_for_offline_outlined,
                  title: const Text('数据库图片本地保存'),
                  description: const Text(
                    '封面首次显示时存一份到本地；关闭则只用临时缓存',
                  ),
                  initialValue: _localSave,
                  onToggle: (value) => _toggleLocalSave(value ?? false),
                ),
                SettingsTile(
                  leading: Icons.image_outlined,
                  title: const Text('清除图片缓存'),
                  description: Text(_cacheDescription(snapshot)),
                  enabled: snapshot.connectionState == ConnectionState.done &&
                      !_clearing,
                  onPressed: (_) => _confirmClear(),
                  trailing: snapshot.connectionState == ConnectionState.done &&
                          snapshot.hasError &&
                          !_clearing
                      ? IconButton(
                          tooltip: '重新统计',
                          onPressed: _refreshSize,
                          icon: const Icon(Icons.refresh_rounded),
                        )
                      : const Icon(Icons.cleaning_services_rounded),
                ),
              ],
            ),
            SettingsSection(
              title: const Text('诊断'),
              tiles: [
                SettingsTile(
                  leading: Icons.receipt_long_rounded,
                  title: const Text('错误日志'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onPressed: (_) => context.pushNamed(
                    settingsPanePath(context, '/storage/logs'),
                  ),
                ),
                SettingsTile(
                  leading: Icons.sync_problem_rounded,
                  title: const Text('同步冲突记录'),
                  description: FutureBuilder<int>(
                    future: _conflictCount,
                    builder: (context, snapshot) {
                      final count = snapshot.data;
                      if (count == null ||
                          snapshot.connectionState != ConnectionState.done) {
                        return const Text('正在读取…');
                      }
                      if (count == 0) {
                        return const Text('没有冲突记录');
                      }
                      return Text('最近 $count 次冲突 · 点开看本机哪些改动没上传');
                    },
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onPressed: (_) async {
                    await context.pushNamed(
                      settingsPanePath(context, '/storage/sync-conflicts'),
                    );
                    if (!mounted) return;
                    // 回来时可能刚清空过，副标题要跟着变。
                    setState(() => _conflictCount = _loadConflictCount());
                  },
                ),
              ],
            ),
            SettingsSection(
              title: const Text('危险操作'),
              bottomInfo: const Text(
                '删除全部数据后无法恢复，建议先到「数据与备份」导出一份备份。',
              ),
              tiles: [
                SettingsTile(
                  leading: Icons.delete_forever_rounded,
                  title: Text(
                    '删除全部数据',
                    style: TextStyle(color: colorScheme.error),
                  ),
                  description: Text(
                    _wiping ? '正在删除全部数据…' : '清空全部数据，恢复成全新安装状态',
                  ),
                  enabled: !_wiping && !_clearing,
                  onPressed: (_) => _confirmWipeAllData(),
                  trailing: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
