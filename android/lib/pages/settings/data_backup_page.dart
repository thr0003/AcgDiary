import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/settings/settings_list.dart';
import 'package:acg_diary/services/export/export_service.dart';
import 'package:acg_diary/services/library/backup_service.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';
import 'package:acg_diary/utils/device.dart';
import 'package:acg_diary/utils/kf_date.dart' as kf;

/// 「数据与备份」：本地 JSON 导入导出 + WebDAV 全量同步。
class DataBackupPage extends StatefulWidget {
  const DataBackupPage({super.key});

  @override
  State<DataBackupPage> createState() => _DataBackupPageState();
}

class _DataBackupPageState extends State<DataBackupPage> {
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

  String _shortError(Object error) {
    final text = error.toString();
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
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
      KazumiLogger().w('DataBackupPage: $label failed', error: error);
      if (mounted) _message('$label失败：${_shortError(error)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final store = LibraryStore.instance;
    final animeCount = store.allAnime.length;
    final diaryCount = store.allDiaries.length;
    final widgetCount = WidgetStore.instance.allTierLists.length +
        WidgetStore.instance.allAwardProjects.length +
        WidgetStore.instance.allReminders.length;
    if (animeCount == 0 && diaryCount == 0 && widgetCount == 0) {
      _message('还没有可以导出的数据');
      return;
    }
    final date = DateTime.now().toIso8601String().substring(0, 10);
    final fileName = 'acgdiary-$date.json';
    await _run('导出', () async {
      final bytes = utf8.encode(await BackupService.exportJson());
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出数据',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (path == null) return;
      if (!mounted) return;
      _message('已导出 $animeCount 部番剧、$diaryCount 篇日记、$widgetCount 项小组件');
    });
  }

  /// 数据 + 图片打成 zip。
  ///
  /// 图片先写到临时文件（`ZipFileEncoder` 边写边落盘，不会把几百 MB 塞进
  /// 内存），桌面端再把文件复制到用户选的位置；安卓的保存接口必须给字节，
  /// 所以那里才读进内存。
  Future<void> _exportZip() async {
    final store = LibraryStore.instance;
    final animeCount = store.allAnime.length;
    final diaryCount = store.allDiaries.length;
    final widgetCount = WidgetStore.instance.allTierLists.length +
        WidgetStore.instance.allAwardProjects.length +
        WidgetStore.instance.allReminders.length;
    if (animeCount == 0 && diaryCount == 0 && widgetCount == 0) {
      _message('还没有可以导出的数据');
      return;
    }
    final date = DateTime.now().toIso8601String().substring(0, 10);
    final fileName = 'acgdiary-$date.zip';
    await _run('导出数据并打包图片', () async {
      final tempDir = await getTemporaryDirectory();
      final temp = File('${tempDir.path}${Platform.pathSeparator}acgdiary-export-$date.zip');
      final exported = await BackupService.exportZip(targetPath: temp.path);
      try {
        if (isDesktop()) {
          final path = await FilePicker.platform.saveFile(
            dialogTitle: '导出数据并打包图片',
            fileName: fileName,
            type: FileType.custom,
            allowedExtensions: const ['zip'],
            lockParentWindow: true,
          );
          if (path == null) return;
          await exported.file.copy(path);
        } else {
          final size = await exported.file.length();
          // 安卓的保存接口必须把整个包读进内存，太大容易把进程撑爆。
          if (size > 512 * 1024 * 1024) {
            if (mounted) _message('压缩包超过 512 MB，手机上无法保存，请改用电脑导出');
            return;
          }
          final bytes = await exported.file.readAsBytes();
          await FilePicker.platform.saveFile(
            dialogTitle: '导出数据并打包图片',
            fileName: fileName,
            type: FileType.custom,
            allowedExtensions: const ['zip'],
            bytes: bytes,
          );
        }
        if (!mounted) return;
        _message('已导出 $animeCount 部番剧、$diaryCount 篇日记、'
            '$widgetCount 项小组件，含 ${exported.images} 张图片');
      } finally {
        // 临时包不管成功失败都清掉，别在系统临时目录里留几百 MB。
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
    });
  }

  /// 数据库 xlsx：档案 + 简评两张工作表。
  Future<void> _exportAnimeXlsx() async {
    final animeCount = LibraryStore.instance.allAnime.length;
    if (animeCount == 0) {
      _message('还没有可以导出的档案');
      return;
    }
    await _run('导出数据库', () async {
      final file = ExportService.buildAnimeXlsx();
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出数据库（xlsx）',
        fileName: file.fileName,
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
        bytes: file.bytes,
        lockParentWindow: true,
      );
      if (path == null || !mounted) return;
      _message('已导出 $animeCount 部番剧到 ${file.fileName}');
    });
  }

  /// 计划表 xlsx：每个计划一张工作表，空计划跳过。
  Future<void> _exportPlansXlsx() async {
    final plans = LibraryStore.instance.allPlans
        .where((plan) => plan.entryKeys.isNotEmpty)
        .toList();
    if (plans.isEmpty) {
      _message('还没有非空的计划');
      return;
    }
    await _run('导出计划表', () async {
      final file = ExportService.buildPlansXlsx();
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出计划表（xlsx）',
        fileName: file.fileName,
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
        bytes: file.bytes,
        lockParentWindow: true,
      );
      if (path == null || !mounted) return;
      _message('已导出 ${plans.length} 个计划到 ${file.fileName}');
    });
  }

  /// 日记 docx：全部日记按日期倒序，含配图。
  Future<void> _exportDiariesDocx() async {
    final diaryCount = LibraryStore.instance.allDiaries.length;
    if (diaryCount == 0) {
      _message('还没有可以导出的日记');
      return;
    }
    await _run('导出日记', () async {
      final file = await ExportService.buildDiariesDocx();
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出日记（docx）',
        fileName: file.fileName,
        type: FileType.custom,
        allowedExtensions: const ['docx'],
        bytes: file.bytes,
        lockParentWindow: true,
      );
      if (path == null || !mounted) return;
      _message('已导出 $diaryCount 篇日记到 ${file.fileName}');
    });
  }

  /// 导入备份：`.json` 只有数据，`.zip` 是数据 + 图片。
  Future<void> _import({required bool packed}) async {
    await _run('导入', () async {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: packed ? '选择打包图片的备份（zip）' : '选择备份文件（json）',
        type: FileType.custom,
        allowedExtensions: packed ? const ['zip'] : const ['json'],
        // zip 可能几百 MB，只取路径，流式解码；json 体积小，直接读字节兜底。
        withData: !packed,
        lockParentWindow: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final path = file.path;
      final bytes = file.bytes;
      final ({int changed, int skipped, int images}) result;
      try {
        if (path != null) {
          result = await BackupService.importFile(path);
        } else if (bytes != null) {
          result = await BackupService.importJsonText(
            utf8.decode(bytes, allowMalformed: true),
          );
        } else {
          if (mounted) _message('读取文件失败');
          return;
        }
      } on FormatException catch (error) {
        if (mounted) _message(error.message);
        return;
      }
      if (!mounted) return;
      if (result.changed == 0) {
        _message('没有需要更新的记录，本地数据已是最新');
      } else {
        _message('已合并 ${result.changed} 条记录'
            '${result.skipped > 0 ? '，跳过 ${result.skipped} 条较旧记录' : ''}'
            '${result.images > 0 ? '，还原 ${result.images} 张图片' : ''}');
      }
    });
  }

  Future<void> _testConnection() async {
    await _run('测试连接', () async {
      await _saveConnection();
      await KanfanSync.instance.testConnection();
      if (!mounted) return;
      _message('WebDAV 连接正常');
    });
  }

  Future<void> _syncNow() async {
    await _run('同步', () async {
      await _saveConnection();
      final report = await KanfanSync.instance.syncNow();
      if (!mounted) return;
      if (!report.isSuccess) {
        _message(report.message.isEmpty ? '同步失败' : report.message);
        return;
      }
      await GStorage.putSetting(
          AppSettings.webdavLastSyncAt, DateTime.now().millisecondsSinceEpoch);
      if (!mounted) return;
      setState(() => _lastSyncAt = DateTime.now().millisecondsSinceEpoch);
      _message(report.message.isEmpty ? '同步完成' : report.message);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = LibraryStore.instance;
    final animeCount = store.allAnime.length;
    final diaryCount = store.allDiaries.length;
    final planCount = store.allPlans.length;
    final widgetCount = WidgetStore.instance.allTierLists.length +
        WidgetStore.instance.allAwardProjects.length +
        WidgetStore.instance.allReminders.length;
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return SettingsDetailScaffold(
      title: const Text('数据与备份'),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 12),
            child: Text(
              '当前共 $animeCount 部番剧、$diaryCount 篇日记、$planCount 个计划、$widgetCount 项小组件',
              style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          SettingsSection(
            title: const Text('本地备份'),
            bottomInfo: const Text(
              '「导出数据」只有文本，几 MB，日常备份和同步用它；'
              '「导出数据并打包图片」额外带上本地保存的封面与配图（zip），换机不用重新下载。',
            ),
            tiles: [
              SettingsTile(
                leading: Icons.upload_file_rounded,
                title: const Text('导出数据'),
                description: const Text(
                  '档案 / 日记 / 计划表 / 小组件，不含图片；导入后封面按地址重新抓取',
                ),
                onPressed: _busy ? null : (context) => _export(),
              ),
              SettingsTile(
                leading: Icons.folder_zip_rounded,
                title: const Text('导出数据并打包图片'),
                description: const Text(
                  '上面的数据 + 本地图片，zip 格式；图片多的库文件会比较大',
                ),
                onPressed: _busy ? null : (context) => _exportZip(),
              ),
              SettingsTile(
                leading: Icons.download_rounded,
                title: const Text('导入数据'),
                description: const Text('读取 json 备份，与本地数据合并，后修改的记录胜出'),
                onPressed: _busy ? null : (context) => _import(packed: false),
              ),
              SettingsTile(
                leading: Icons.unarchive_rounded,
                title: const Text('导入数据与打包图片'),
                description: const Text(
                  '读取 zip 备份，数据与图片一起还原；缺图的条目之后按地址补回来',
                ),
                onPressed: _busy ? null : (context) => _import(packed: true),
              ),
            ],
          ),
          SettingsSection(
            title: const Text('导出表格与文档'),
            bottomInfo: const Text(
              'xlsx 用 Excel / WPS 打开，docx 用 Word / WPS 打开；导出只读本地数据，不会改动任何记录。',
            ),
            tiles: [
              SettingsTile(
                leading: Icons.table_chart_rounded,
                title: const Text('导出数据库 (xlsx)'),
                description: const Text('「档案」+「简评」两张工作表，按现有档案逐部一行'),
                onPressed: _busy ? null : (context) => _exportAnimeXlsx(),
              ),
              SettingsTile(
                leading: Icons.table_rows_rounded,
                title: const Text('导出计划表 (xlsx)'),
                description: const Text('每个计划一张工作表，空计划跳过'),
                onPressed: _busy ? null : (context) => _exportPlansXlsx(),
              ),
              SettingsTile(
                leading: Icons.description_rounded,
                title: const Text('导出日记 (docx)'),
                description: const Text('全部日记按日期倒序，标题 / 日期 / 关联番剧 / 正文 / 配图'),
                onPressed: _busy ? null : (context) => _exportDiariesDocx(),
              ),
            ],
          ),
          SettingsSection(
            title: const Text('WebDAV 同步'),
            bottomInfo: Text(
              _lastSyncAt == 0
                  ? '填好服务器地址与账号后，可手动同步；开启自动同步后每次启动会拉取一次。'
                  : '上次同步：${kf.formatDateTimeMinute(DateTime.fromMillisecondsSinceEpoch(_lastSyncAt))}',
            ),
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
              SettingsTile.switchTile(
                leading: Icons.sync_rounded,
                title: const Text('启动时自动同步'),
                description: const Text('每次打开应用时先拉取远端数据再合并'),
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
                description: const Text('拉取远端 → 合并 → 上传'),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        obscureText: obscure,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          suffixIcon: trailing,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}
