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
import 'package:acg_diary/utils/device.dart';

/// 「数据与备份」：本地 zip / json 导入导出，以及 xlsx / docx 导出。
///
/// WebDAV 同步已独立成「WebDAV 同步」页（2026-12-05）。
class DataBackupPage extends StatefulWidget {
  const DataBackupPage({super.key});

  @override
  State<DataBackupPage> createState() => _DataBackupPageState();
}

class _DataBackupPageState extends State<DataBackupPage> {
  bool _busy = false;

  String _shortError(Object error) {
    final text = error.toString();
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }

  void _message(String message) {
    KazumiDialog.showToast(context: context, message: message);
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

  /// 导出「数据 + 图片」zip。
  ///
  /// [includeCache] 为 true 时额外带上 `cover_*` 封面文件（换机不用重下封面，
  /// 包更大）；默认为 false，只带日记配图 / 小组件自选图这类用户自己的图。
  /// 那些封面文件只有打开「数据库图片本地保存」后才会存在，所以开关没开时
  /// 这项导出没有意义，调用前会拦一次。
  ///
  /// 图片先写到临时文件（`ZipFileEncoder` 边写边落盘，不会把几百 MB 塞进
  /// 内存），桌面端再把文件复制到用户选的位置；安卓的保存接口必须给字节，
  /// 所以那里才读进内存。
  Future<void> _exportArchive({required bool includeCache}) async {
    if (includeCache &&
        !GStorage.getSetting(AppSettings.libraryImageLocalSave)) {
      _message('请先打开「数据库图片本地保存」再导出封面文件');
      return;
    }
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
    final label = includeCache ? '导出数据（连封面文件）' : '导出数据';
    await _run(label, () async {
      final tempDir = await getTemporaryDirectory();
      final temp = File(
          '${tempDir.path}${Platform.pathSeparator}acgdiary-export-$date.zip');
      final exported = await BackupService.exportZip(
        targetPath: temp.path,
        includeCache: includeCache,
      );
      try {
        if (isDesktop()) {
          final path = await FilePicker.platform.saveFile(
            dialogTitle: label,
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
            dialogTitle: label,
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

  /// 导入备份：`.zip`（数据 + 图片）和旧的 `.json`（只有数据 / base64 图）都认。
  Future<void> _import() async {
    await _run('导入', () async {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: '选择备份文件（zip / json）',
        type: FileType.custom,
        allowedExtensions: const ['zip', 'json'],
        // zip 可能几百 MB，只取路径，流式解码；万一拿不到路径再退回字节。
        withData: false,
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

  @override
  Widget build(BuildContext context) {
    final store = LibraryStore.instance;
    final animeCount = store.allAnime.length;
    final diaryCount = store.allDiaries.length;
    final planCount = store.allPlans.length;
    final widgetCount = WidgetStore.instance.allTierLists.length +
        WidgetStore.instance.allAwardProjects.length +
        WidgetStore.instance.allReminders.length;
    final localSave = GStorage.getSetting(AppSettings.libraryImageLocalSave);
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
            tiles: [
              SettingsTile(
                leading: Icons.archive_rounded,
                title: const Text('导出数据'),
                onPressed: _busy
                    ? null
                    : (context) => _exportArchive(includeCache: false),
              ),
              // 封面文件是「数据库图片本地保存」攒下来的副本，开关没开就没有
              // 东西可带，直接禁用。
              SettingsTile(
                leading: Icons.folder_zip_rounded,
                title: const Text('导出数据（连封面文件）'),
                enabled: localSave && !_busy,
                onPressed: (context) => _exportArchive(includeCache: true),
              ),
              SettingsTile(
                leading: Icons.unarchive_rounded,
                title: const Text('导入数据'),
                onPressed: _busy ? null : (context) => _import(),
              ),
            ],
          ),
          SettingsSection(
            title: const Text('导出表格与文档'),
            tiles: [
              SettingsTile(
                leading: Icons.table_chart_rounded,
                title: const Text('导出数据库 (xlsx)'),
                onPressed: _busy ? null : (context) => _exportAnimeXlsx(),
              ),
              SettingsTile(
                leading: Icons.table_rows_rounded,
                title: const Text('导出计划表 (xlsx)'),
                onPressed: _busy ? null : (context) => _exportPlansXlsx(),
              ),
              SettingsTile(
                leading: Icons.description_rounded,
                title: const Text('导出日记 (docx)'),
                onPressed: _busy ? null : (context) => _exportDiariesDocx(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
