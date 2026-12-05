import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/settings/settings_list.dart';
import 'package:acg_diary/pages/settings/sync_conflict_dialog.dart';
import 'package:acg_diary/pages/settings/sync_result_dialog.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';
import 'package:acg_diary/utils/kf_date.dart' as kf;

/// 「WebDAV 同步」：服务器连接配置 + 手动 / 自动同步。
///
/// 从「数据与备份」里独立出来（2026-12-05），因为这一页会频繁点「立即同步」，
/// 而导入导出属于低频操作，混在一起既长又容易点错。
class WebDavSyncPage extends StatefulWidget {
  const WebDavSyncPage({super.key});

  @override
  State<WebDavSyncPage> createState() => _WebDavSyncPageState();
}

class _WebDavSyncPageState extends State<WebDavSyncPage> {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _busy = false;
  bool _autoSync = false;
  bool _obscurePassword = true;
  int _lastSyncAt = 0;

  @override
  void initState() {
    super.initState();
    _urlController.text = GStorage.getSetting(AppSettings.webdavUrl);
    _userController.text = GStorage.getSetting(AppSettings.webdavUsername);
    _passwordController.text = GStorage.getSetting(AppSettings.webdavPassword);
    _autoSync = GStorage.getSetting(AppSettings.webdavAutoSync);
    _lastSyncAt = GStorage.getSetting(AppSettings.webdavLastSyncAt);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _message(String message) {
    KazumiDialog.showToast(context: context, message: message);
  }

  Future<void> _saveConnection() async {
    await GStorage.putSetting(
        AppSettings.webdavUrl, _urlController.text.trim());
    await GStorage.putSetting(
        AppSettings.webdavUsername, _userController.text.trim());
    await GStorage.putSetting(
        AppSettings.webdavPassword, _passwordController.text);
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      KazumiLogger().w('WebDavSyncPage: $label failed', error: error);
      if (mounted) {
        await SyncResultDialog.showError(context, error, title: '$label没有成功');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 显式保存：只写设置，不连服务器、不同步。
  ///
  /// 「测试连接」「立即同步」也会顺手保存，但用户常常只想改个密码就退出，
  /// 所以三个输入框下面单独给一个保存按钮。
  Future<void> _handleSave() async {
    await _saveConnection();
    if (!mounted) return;
    _message('已保存');
  }

  Future<void> _testConnection() async {
    await _run('测试连接', () async {
      await _saveConnection();
      await KanfanSync.instance.testConnection();
      if (!mounted) return;
      _message('连接正常，账号可用');
    });
  }

  Future<void> _syncNow() async {
    await _run('同步', () async {
      await _saveConnection();
      final report = await KanfanSync.instance.syncNow(
        onConflict: SyncConflictDialog.ask,
      );
      if (!mounted) return;
      if (report.isSuccess) {
        await GStorage.putSetting(AppSettings.webdavLastSyncAt,
            DateTime.now().millisecondsSinceEpoch);
        if (!mounted) return;
        setState(() => _lastSyncAt = DateTime.now().millisecondsSinceEpoch);
      }
      await SyncResultDialog.show(context, report);
      // 整份替换过的话，页面手里的旧对象已经作废：等结果框关掉再回首页，
      // 否则 popUntil 会把刚弹出的结果框一起关掉。
      if (report.replaced) KanfanSync.instance.returnHome();
    });
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return SettingsDetailScaffold(
      title: const Text('WebDAV 同步'),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 12),
            child: Text(
              _lastSyncAt == 0
                  ? '还没同步过。只有一台设备在用时，改完点「立即同步」即可。'
                  : '上次同步：${kf.formatDateTimeMinute(DateTime.fromMillisecondsSinceEpoch(_lastSyncAt))}',
              style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          SettingsSection(
            title: const Text('服务器'),
            tiles: [
              _FieldTile(
                label: '服务器地址',
                hint: 'https://dav.example.com/remote.php/dav/files/user',
                controller: _urlController,
                keyboardType: TextInputType.url,
              ),
              _FieldTile(
                label: '用户名',
                hint: '登录账号',
                controller: _userController,
              ),
              _FieldTile(
                label: '密码',
                hint: '登录密码或应用专用密码',
                controller: _passwordController,
                obscure: _obscurePassword,
                trailing: IconButton(
                  icon: Icon(_obscurePassword
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
            ],
          ),
          // 和输入框的描边左右对齐（分组外边距 16 + 输入框内边距 16）。
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 20),
            child: SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton(
                onPressed: _busy ? null : _handleSave,
                child: const Text('保存'),
              ),
            ),
          ),
          SettingsSection(
            title: const Text('同步'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.sync_rounded,
                title: const Text('启动时自动同步'),
                description: const Text('每次打开应用时拉取一次云端改动（不上传）'),
                initialValue: _autoSync,
                onToggle: (value) async {
                  final enabled = value ?? false;
                  setState(() => _autoSync = enabled);
                  await GStorage.putSetting(
                      AppSettings.webdavAutoSync, enabled);
                },
              ),
              SettingsTile(
                leading: Icons.wifi_tethering_rounded,
                title: const Text('测试连接'),
                onPressed: _busy ? null : (context) => _testConnection(),
              ),
              SettingsTile(
                leading: Icons.cloud_sync_rounded,
                title: const Text('立即同步'),
                description: const Text(
                  '没有改动就什么都不做；有改动整份上传；云端变了整份下载替换',
                ),
                trailing: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onPressed: _busy ? null : (context) => _syncNow(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FieldTile extends StatelessWidget {
  const _FieldTile({
    required this.label,
    required this.hint,
    required this.controller,
    this.keyboardType,
    this.obscure = false,
    this.trailing,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  final bool obscure;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    // 2026-12-05 用户要求：三个输入框右侧都给一个叉号，一键清空当前框。
    // 只在有内容时出现（空框摆个叉号没意义），点完不自动保存 —— 还是要按
    // 下面的「保存」按钮才写盘，和改字是一样的语义。
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final hasText = value.text.isNotEmpty;
          final clear = hasText
              ? IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  tooltip: '清空',
                  visualDensity: VisualDensity.compact,
                  onPressed: controller.clear,
                )
              : null;

          // 密码框本来就有个小眼睛：眼睛在前、叉号在最右（用户 2026-12-05 指定）。
          final Widget? suffix = clear != null && trailing != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [trailing!, clear],
                )
              : clear ?? trailing;

          return TextField(
            controller: controller,
            keyboardType: keyboardType,
            obscureText: obscure,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              suffixIcon: suffix,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          );
        },
      ),
    );
  }
}
