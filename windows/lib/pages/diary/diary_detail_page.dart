import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/diary/diary_editor_page.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/utils/kf_date.dart';

/// 日记查看页：只读，右上「编辑」才进编辑页。
///
/// 挂在根级路由 `/diaryDetail/:diaryId`，属于二级页面：整页覆盖导航壳
/// （底栏 / 侧栏都不显示），并跟随 `pageTransitionsTheme2024` 的转场。
class DiaryDetailPage extends StatefulWidget {
  const DiaryDetailPage({super.key, required this.diaryId});

  final String diaryId;

  @override
  State<DiaryDetailPage> createState() => _DiaryDetailPageState();
}

class _DiaryDetailPageState extends State<DiaryDetailPage> {
  DiaryEntry? _diary;

  @override
  void initState() {
    super.initState();
    _diary = LibraryStore.instance.diaryById(widget.diaryId);
  }

  // ------------------------------------------------------------------ 操作

  Future<void> _edit() async {
    final diary = _diary;
    if (diary == null) return;
    await context.pushNamed(
      '/diaryEditor/',
      arguments: DiaryEditorArgs(diary: diary),
    );
    if (!mounted) return;
    _diary = LibraryStore.instance.diaryById(widget.diaryId);
    if (_diary == null) {
      // 在编辑页里删掉了这篇：查看页没有内容可看，直接退回列表。
      context.pop();
      return;
    }
    setState(() {});
  }

  Future<void> _delete() async {
    final diary = _diary;
    if (diary == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这篇日记？'),
        content: const Text('删除后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await LibraryStore.instance.deleteDiary(diary.id);
    if (mounted) context.pop();
  }

  // ------------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    final diary = _diary;
    return Scaffold(
      appBar: SysAppBar(
        title: const Text('日记'),
        actions: [
          if (diary != null)
            IconButton(
              tooltip: '编辑',
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          if (diary != null)
            KazumiMoreButton(
              menuChildren: [
                KazumiMenuItem(
                  label: '删除',
                  leadingIcon: const Icon(Icons.delete_outline),
                  destructive: true,
                  onPressed: _delete,
                ),
              ],
            ),
        ],
      ),
      body: diary == null ? _missing(context) : _content(context, diary),
    );
  }

  Widget _missing(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.menu_book_outlined,
            size: 40,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            '这篇日记已经不在了',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: () => context.pop(),
            child: const Text('返回'),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, DiaryEntry diary) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final animes = _linkedAnimes;
    final content = diary.content.trim();
    final meta = _metaLine(diary);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        child: Center(
          child: ConstrainedBox(
            // 与编辑页同一档阅读宽度，宽屏上不拉成一整行。
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.event_outlined,
                      size: 14,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${fullDateLabel(diary.dateTime)} '
                      '${weekdayLabel(diary.dateTime.weekday)}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                    if (diary.images.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Icon(
                        Icons.photo_library_outlined,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${diary.images.length}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  diary.displayTitle,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                if (animes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in animes)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: ActionChip(
                            avatar: Icon(
                              Icons.movie_outlined,
                              size: 14,
                              color: colors.primary,
                            ),
                            label: Text(
                              entry.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            labelStyle: theme.textTheme.labelSmall,
                            visualDensity: VisualDensity.compact,
                            onPressed: () => context.pushNamed(
                              '/animeDetail/',
                              arguments: AnimeDetailArgs(key: entry.key),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                if (content.isEmpty)
                  Text(
                    '这篇日记没有正文',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  )
                else
                  // 可选中复制；长文行高放到 1.85，跨行不挤在一起。
                  SelectableText(
                    diary.content,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.85),
                  ),
                if (diary.images.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  _imageGrid(context, diary.images),
                ],
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Divider(height: 1, color: colors.outlineVariant),
                  const SizedBox(height: 12),
                  Text(
                    meta,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<AnimeEntry> get _linkedAnimes => [
    for (final key in _diary?.linkedAnimeKeys ?? const <String>[])
      ?LibraryStore.instance.animeByKey(key),
  ];

  /// 底注：有开写时间就写「写于 …（用了 N 分钟）」，老数据退回「最后修改」。
  String _metaLine(DiaryEntry diary) {
    final started = diary.startedAtTime;
    if (started != null) {
      final buffer = StringBuffer('写于 ${formatDateTimeMinute(started)}');
      final finished = diary.finishedAtTime;
      if (finished != null) {
        final minutes = finished.difference(started).inMinutes;
        if (minutes > 0) buffer.write(' · 用了 $minutes 分钟');
      }
      return buffer.toString();
    }
    if (diary.updatedAt > 0) {
      final updated = DateTime.fromMillisecondsSinceEpoch(diary.updatedAt);
      return '最后修改 ${formatDateTimeMinute(updated)}';
    }
    return '';
  }

  Widget _imageGrid(BuildContext context, List<String> images) {
    if (images.length == 1) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 240,
          width: double.infinity,
          child: _image(context, images.first),
        ),
      );
    }
    return GridView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: images.length,
      itemBuilder: (context, index) => ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => _preview(context, images[index]),
            child: _image(context, images[index]),
          ),
        ),
      ),
    );
  }

  Widget _image(BuildContext context, String path) {
    final colors = Theme.of(context).colorScheme;
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Icon(Icons.broken_image_outlined, color: colors.onSurfaceVariant),
      ),
    );
  }

  void _preview(BuildContext context, String path) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (context) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(20),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: double.infinity,
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                minScale: 0.8,
                maxScale: 4,
                child: Image.file(
                  File(path),
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => const Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white54,
                      size: 40,
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.topRight,
                child: IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
