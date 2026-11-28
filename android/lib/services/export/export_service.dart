import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/services/export/docx_writer.dart';
import 'package:acg_diary/services/export/xlsx_writer.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

/// 一份导出结果：建议文件名 + 字节。
class ExportFile {
  const ExportFile({required this.fileName, required this.bytes});

  final String fileName;
  final Uint8List bytes;

  int get sizeInBytes => bytes.length;
}

/// 导出报表 / 文档（xlsx、docx）。
///
/// 全部手写 OOXML 并用项目已有的 `archive` 打包，不新增依赖。
/// 只读 [LibraryStore]，不改任何数据。
class ExportService {
  ExportService._();

  /// 档案表 + 简评表。
  static ExportFile buildAnimeXlsx() {
    final store = LibraryStore.instance;
    final anime = store.allAnime;

    final archiveRows = <List<Object?>>[];
    final reviewRows = <List<Object?>>[];
    for (final entry in anime) {
      // 「记不清了？」的条目：写内部生成的补齐日期（缺的月 / 日补 1），
      // 后面加「 ?」（半角问号，前面一个空格）表示不确定，格式与详情表一致（2021.1.1）。
      // 只有「有模糊标记但日期为空」这种异常数据才退回「约 2021 年」文案。
      final startDot = formatDotDate(entry.startDate);
      final finishDot = formatDotDate(entry.finishDate);
      final startLabel = entry.hasStartApprox
          ? (startDot.isEmpty ? entry.startApproxShortLabel : '$startDot ?')
          : entry.startDate;
      final finishLabel = entry.hasFinishApprox
          ? (finishDot.isEmpty ? entry.finishApproxShortLabel : '$finishDot ?')
          : entry.finishDate;
      archiveRows.add(<Object?>[
        entry.bangumiId > 0 ? entry.bangumiId : '',
        _titleOf(entry),
        entry.airQuarterLabel,
        startLabel,
        finishLabel,
        entry.status.label,
        entry.personalRating < 0 ? null : entry.personalRating,
        entry.personalTags.join(';'),
      ]);
      for (final review in entry.sortedReviews) {
        final text = review.text.trim();
        if (text.isEmpty) continue;
        reviewRows.add(<Object?>[
          entry.bangumiId > 0 ? entry.bangumiId : '',
          _titleOf(entry),
          review.date,
          text,
        ]);
      }
    }

    final writer = XlsxWriter([
      XlsxSheet(
        name: '档案',
        headers: const [
          'Bgm ID',
          '番剧名',
          '放送季度',
          '开始观看日期',
          '结束观看日期',
          '状态',
          '个人评分',
          '个人标签',
        ],
        rows: archiveRows,
        columnWidths: const [10, 36, 13, 16, 16, 10, 10, 30],
        decimalColumns: const {6},
      ),
      XlsxSheet(
        name: '简评',
        headers: const ['Bgm ID', '番剧名', '日期', '简评内容'],
        rows: reviewRows,
        columnWidths: const [10, 36, 13, 80],
      ),
    ]);

    return ExportFile(fileName: '数据库${_today()}.xlsx', bytes: writer.build());
  }

  /// 计划表：每个计划一张表，空计划跳过。
  static ExportFile buildPlansXlsx() {
    final store = LibraryStore.instance;
    final plans =
        store.allPlans.where((plan) => plan.entryKeys.isNotEmpty).toList();
    if (plans.isEmpty) {
      throw StateError('还没有非空的计划');
    }

    final usedNames = <String>{};
    final sheets = <XlsxSheet>[];
    for (final plan in plans) {
      final rows = <List<Object?>>[];
      for (var i = 0; i < plan.entryKeys.length; i++) {
        final entry = store.animeByKey(plan.entryKeys[i]);
        rows.add(<Object?>[
          i + 1,
          entry == null
              ? ''
              : (entry.bangumiId > 0 ? entry.bangumiId : ''),
          entry == null ? '' : _titleOf(entry),
          entry?.airQuarterLabel ?? '',
          entry?.status.label ?? '',
          entry?.personalTags.join(';') ?? '',
        ]);
      }
      sheets.add(XlsxSheet(
        name: _sheetName(plan.name, usedNames),
        headers: const ['序号', 'Bgm ID', '番剧名', '放送季度', '状态', '个人标签'],
        rows: rows,
        columnWidths: const [6, 10, 36, 13, 10, 30],
      ));
    }

    return ExportFile(
      fileName: '计划表${_today()}.xlsx',
      bytes: XlsxWriter(sheets).build(),
    );
  }

  /// 日记 docx：全部日记按日期倒序，一页一篇的块结构。
  static Future<ExportFile> buildDiariesDocx() async {
    final diaries = LibraryStore.instance.allDiaries.toList()
      ..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        if (byDate != 0) return byDate;
        return b.updatedAt.compareTo(a.updatedAt);
      });

    final writer = DocxWriter();
    writer.title('看番日记');
    writer.subtitle('导出日期：${_today()} · 共 ${diaries.length} 篇');

    for (var i = 0; i < diaries.length; i++) {
      final diary = diaries[i];
      writer.heading(diary.displayTitle);
      writer.meta('日期：${diary.date}');
      final animeNames = _linkedAnimeNames(diary.linkedAnimeKeys);
      if (animeNames.isNotEmpty) {
        writer.meta('关联番剧：$animeNames');
      }

      final content = diary.content.replaceAll('\r\n', '\n');
      if (content.trim().isNotEmpty) {
        for (final line in content.split('\n')) {
          writer.paragraph(line);
        }
      }

      for (final path in diary.images) {
        final image = await _prepareImage(path);
        if (image != null) writer.image(image);
      }

      if (i != diaries.length - 1) {
        writer.separator('——————————');
      }
    }

    return ExportFile(
      fileName: '日记${_today()}.docx',
      bytes: writer.build(),
    );
  }

  /// 番剧名列优先用中文名；本地手建档没有中文名时退回 displayTitle，避免整列空白。
  static String _titleOf(AnimeEntry entry) {
    final cn = entry.titleCn.trim();
    return cn.isNotEmpty ? cn : entry.displayTitle;
  }

  static String _linkedAnimeNames(List<String> keys) {
    final store = LibraryStore.instance;
    final names = <String>[];
    for (final key in keys) {
      final entry = store.animeByKey(key);
      final name = entry?.displayTitle.trim() ?? '';
      if (name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    return names.join('、');
  }

  /// 读出图片字节并拿到像素尺寸；webp / gif / bmp 统一转成 PNG 再嵌入。
  static Future<DocxImage?> _prepareImage(String path) async {
    if (path.trim().isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final raw = await file.readAsBytes();
    if (raw.isEmpty) return null;

    final extension = _extensionOf(path);
    final buffer = await ui.ImmutableBuffer.fromUint8List(raw);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    try {
      if (extension == 'png' || extension == 'jpg' || extension == 'jpeg') {
        return DocxImage(
          bytes: raw,
          extension: extension == 'png' ? 'png' : 'jpeg',
          widthPx: width,
          heightPx: height,
        );
      }
      final codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data == null) return null;
        return DocxImage(
          bytes: data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          ),
          extension: 'png',
          widthPx: width,
          heightPx: height,
        );
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  }

  static String _extensionOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// Excel 表名限制：≤31 字符、不能含 `: \ / ? * [ ]`、不能重名。
  static String _sheetName(String raw, Set<String> used) {
    var name = raw.trim();
    if (name.isEmpty) name = '计划';
    name = name.replaceAll(RegExp(r'[:\\/?*\[\]]'), '_');
    name = name.replaceAll(RegExp(r"^'+"), '').replaceAll(RegExp(r"'+$"), '');
    name = name.trim();
    if (name.isEmpty) name = '计划';
    if (name.length > 31) name = name.substring(0, 31);

    var candidate = name;
    var index = 2;
    while (used.contains(candidate.toLowerCase())) {
      final suffix = '($index)';
      final base = name.length + suffix.length > 31
          ? name.substring(0, 31 - suffix.length)
          : name;
      candidate = '$base$suffix';
      index++;
    }
    used.add(candidate.toLowerCase());
    return candidate;
  }

  static String _today() => formatYmd(DateTime.now());
}
