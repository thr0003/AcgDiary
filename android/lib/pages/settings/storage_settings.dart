import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/settings/settings_list.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/image_cache_service.dart';
import 'package:acg_diary/services/storage/storage.dart';

class StorageSettingsPage extends StatefulWidget {
  const StorageSettingsPage({super.key});

  @override
  State<StorageSettingsPage> createState() => _StorageSettingsPageState();
}

class _StorageSettingsPageState extends State<StorageSettingsPage> {
  final _cache = ImageCacheService();
  late Future<int> _cacheSize = _cache.sizeInBytes();
  bool _clearing = false;
  late bool _localSave = GStorage.getSetting(AppSettings.libraryImageLocalSave);

  void _refreshSize() => setState(() => _cacheSize = _cache.sizeInBytes());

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

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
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
                    trailing:
                        snapshot.connectionState == ConnectionState.done &&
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
                ],
              ),
            ],
          ),
        ),
      );
}
