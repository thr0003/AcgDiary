import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:path/path.dart' as p;
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/modules/entry/review_bubble.dart';
import 'package:acg_diary/pages/diary/diary_images.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/utils/kf_date.dart';

class DiaryEditorArgs {
  const DiaryEditorArgs({this.diary, this.date, this.animeKey});

  final DiaryEntry? diary;

  /// 新建时的默认日期（`yyyy-MM-dd`），为空取今天。
  final String? date;

  /// 新建时预先关联的番剧（从番剧详情页「写一篇」进入）。
  final String? animeKey;
}

class DiaryEditorPage extends StatefulWidget {
  const DiaryEditorPage({super.key, required this.args});

  final DiaryEditorArgs args;

  @override
  State<DiaryEditorPage> createState() => _DiaryEditorPageState();
}

class _DiaryEditorPageState extends State<DiaryEditorPage> {
  static const int _maxImages = 15;

  late final TextEditingController _title = TextEditingController(
    text: widget.args.diary?.title ?? '',
  );
  late final TextEditingController _content = TextEditingController(
    text: widget.args.diary?.content ?? '',
  );

  late DateTime _date;
  late List<String> _animeKeys;
  late List<String> _images;
  late int _startedAt;
  late int _finishedAt;
  DiaryEntry? _existing;
  bool _saving = false;
  bool _confirmingLeave = false;

  @override
  void initState() {
    super.initState();
    _existing = widget.args.diary;
    final initialDate =
        _existing?.dateTime ??
        DateTime.tryParse(widget.args.date ?? '') ??
        DateTime.now();
    _date = DateTime(initialDate.year, initialDate.month, initialDate.day);
    _animeKeys = _existing != null
        ? List<String>.of(_existing!.linkedAnimeKeys)
        : [if ((widget.args.animeKey ?? '').isNotEmpty) widget.args.animeKey!];
    _images = List<String>.of(_existing?.images ?? const []);
    _startedAt = _existing?.startedAt ?? 0;
    _finishedAt = _existing?.finishedAt ?? 0;
    if (_existing == null) {
      // 新建：记下「开写时间」，精确到分钟。
      final now = DateTime.now();
      _startedAt = DateTime(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
      ).millisecondsSinceEpoch;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  List<AnimeEntry> get _linkedAnimes => [
    for (final key in _animeKeys)
      if (LibraryStore.instance.animeByKey(key) case final entry?) entry,
  ];

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1990),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _date = picked);
    }
  }

  void _insertText(String text) {
    if (text.trim().isEmpty) {
      KazumiDialog.showToast(message: '没有可以导入的内容');
      return;
    }
    final current = _content.text;
    final buffer = StringBuffer(current);
    // 导入简评按用户定的格式「贴着正文写」：不补空行、不补换行，直接接上。
    buffer.write(text.trim());
    _content.value = TextEditingValue(
      text: buffer.toString(),
      selection: TextSelection.collapsed(offset: buffer.length),
    );
    setState(() {});
  }

  Future<void> _pickAnimes() async {
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (context) => _AnimePickerDialog(initial: _animeKeys),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _animeKeys = picked;
    });
  }

  Future<void> _importReview() async {
    final animes = _linkedAnimes;
    if (animes.isEmpty) {
      KazumiDialog.showToast(message: '先关联一部番剧');
      return;
    }
    final result = await showDialog<_ReviewImport>(
      context: context,
      builder: (context) => _ReviewImportDialog(animes: animes),
    );
    if (result == null || !mounted) return;
    // 格式已定稿：`"简评正文"-《番剧名》日期简评`，紧凑一行接在正文后面。
    final text = result.bubble.text.trim();
    final date = result.bubble.date;
    _insertText('"$text"-《${result.entry.displayTitle}》$date简评');
  }

  /// 全屏保存图片时的文件名前缀：有标题用标题，没有用日期。
  String get _viewerTitle {
    final title = _title.text.trim();
    return title.isEmpty ? formatYmd(_date) : title;
  }

  Future<void> _addImages() async {
    final remaining = _maxImages - _images.length;
    if (remaining <= 0) {
      KazumiDialog.showToast(message: '最多只能放 $_maxImages 张图片');
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return;
    final dir = Directory(
      '${await AppPaths.supportPath()}${Platform.pathSeparator}diary_images',
    );
    await dir.create(recursive: true);
    final added = <String>[];
    for (final file in result.files.take(remaining)) {
      final source = file.path;
      if (source == null) continue;
      final ext = p.extension(source);
      final name =
          'diary_${DateTime.now().microsecondsSinceEpoch}_${added.length}$ext';
      final target = '${dir.path}${Platform.pathSeparator}$name';
      try {
        await File(source).copy(target);
        added.add(target);
      } catch (_) {
        // 单张失败不影响其它图片。
      }
    }
    if (!mounted) return;
    setState(() => _images = [..._images, ...added]);
    if (added.isEmpty) {
      KazumiDialog.showToast(message: '没有添加成功');
    }
  }

  void _removeImage(String path) {
    setState(() => _images = List<String>.of(_images)..remove(path));
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  /// 返回上一级前先确认：改了一半直接退出去就白写了。
  Future<void> _confirmLeave() async {
    if (_confirmingLeave) return;
    _confirmingLeave = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('放弃这次的修改？'),
        content: const Text('做出的修改将不会保存。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    _confirmingLeave = false;
    if (discard != true || !mounted) return;
    context.pop();
  }

  Future<bool> _save({bool finish = false}) async {
    if (_saving) return false;
    final title = _title.text.trim();
    final content = _content.text;
    if (title.isEmpty && content.trim().isEmpty && _images.isEmpty) {
      KazumiDialog.showToast(message: '标题、正文和图片都是空的，先写点什么');
      return false;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      // 写完时间只写一次：第一次点「保存并完成」时定下来，之后编辑不再覆盖；
      // 开写时间同理，只在新建时记过一次。
      final finishedAt = _finishedAt != 0
          ? _finishedAt
          : (finish
                ? DateTime(
                    now.year,
                    now.month,
                    now.day,
                    now.hour,
                    now.minute,
                  ).millisecondsSinceEpoch
                : 0);
      final diary =
          (_existing ??
                  DiaryEntry(
                    id: 'diary-${now.millisecondsSinceEpoch}',
                    title: title,
                    content: content,
                    date: formatYmd(_date),
                  ))
              .copyWith(
                title: title,
                content: content,
                date: formatYmd(_date),
                animeKey: _animeKeys.isEmpty ? '' : _animeKeys.first,
                animeKeys: _animeKeys,
                images: _images,
                startedAt: _startedAt,
                finishedAt: finishedAt,
              );
      final saved = await LibraryStore.instance.saveDiary(diary);
      _existing = saved;
      if (mounted) setState(() => _finishedAt = saved.finishedAt);
      return true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 唯一的保存出口：保存并标记完成。原来的「保存」按钮已去掉，避免和它重复。
  Future<void> _saveAndClose() async {
    final ok = await _save(finish: true);
    if (!ok || !mounted) return;
    KazumiDialog.showToast(message: '已标记为完成');
    context.pop();
  }

  Future<void> _delete() async {
    final id = _existing?.id;
    if (id == null) return;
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
    await LibraryStore.instance.deleteDiary(id);
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return PopScope(
      // 返回上一级（应用栏箭头 / 系统返回）一律先确认；保存和删除成功走的是
      // Navigator.pop，直接出栈，不会被这里拦。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        appBar: SysAppBar(
          leading: IconButton(
            tooltip: '返回',
            onPressed: _confirmLeave,
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(_existing == null ? '写日记' : '编辑日记'),
          actions: [
            // 保存和下面那个「完成」重复，只留「完成」；删除随之成为最右一个操作。
            if (_existing != null)
              IconButton(
                tooltip: '删除',
                onPressed: _delete,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _section(
                      theme,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _title,
                            textInputAction: TextInputAction.next,
                            style: theme.textTheme.titleMedium,
                            decoration: const InputDecoration(
                              labelText: '标题',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _FieldPill(
                                  label: '日期',
                                  value: formatYmd(_date),
                                  icon: Icons.event_outlined,
                                  onTap: _pickDate,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _AnimeMultiField(
                                  count: _animeKeys.length,
                                  onTap: _pickAnimes,
                                ),
                              ),
                            ],
                          ),
                          if (_animeKeys.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final entry in _linkedAnimes)
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 220,
                                    ),
                                    child: InputChip(
                                      label: Text(
                                        entry.displayTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      onDeleted: () => setState(() {
                                        _animeKeys = List<String>.of(_animeKeys)
                                          ..remove(entry.key);
                                      }),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    _section(
                      theme,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('正文', style: theme.textTheme.titleSmall),
                              const Spacer(),
                              ActionChip(
                                label: const Text(
                                  '+ 导入简评',
                                  style: TextStyle(fontSize: 11),
                                ),
                                visualDensity: VisualDensity.compact,
                                onPressed: _linkedAnimes.isEmpty
                                    ? null
                                    : _importReview,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _content,
                            minLines: 12,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            decoration: const InputDecoration(
                              hintText: '今天看了什么、想了什么…',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    _section(
                      theme,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('图片', style: theme.textTheme.titleSmall),
                              const Spacer(),
                              Text(
                                '与正文分开保存 · ${_images.length}/$_maxImages',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (var i = 0; i < _images.length; i++)
                                _ImageThumb(
                                  path: _images[i],
                                  onTap: () => DiaryImageViewer.open(
                                    context,
                                    paths: List<String>.of(_images),
                                    initialIndex: i,
                                    title: _viewerTitle,
                                  ),
                                  onRemove: () => _removeImage(_images[i]),
                                ),
                              if (_images.length < _maxImages)
                                _AddImageTile(onTap: _addImages),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Windows 内容够宽，这一行不用再套一张卡片底，按钮直接排右下。
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : () => _saveAndClose(),
                        icon: const Icon(Icons.check, size: 18),
                        label: const Text('完成'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(ThemeData theme, {required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: child,
    );
  }
}

class _ReviewImport {
  const _ReviewImport({required this.entry, required this.bubble});

  final AnimeEntry entry;
  final ReviewBubble bubble;
}

/// 从数据库里搜索、多选番剧。
class _AnimePickerDialog extends StatefulWidget {
  const _AnimePickerDialog({required this.initial});

  final List<String> initial;

  @override
  State<_AnimePickerDialog> createState() => _AnimePickerDialogState();
}

class _AnimePickerDialogState extends State<_AnimePickerDialog> {
  late final TextEditingController _search = TextEditingController();
  late final Set<String> _selected = Set<String>.of(widget.initial);
  AnimeStatus? _status;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<AnimeEntry> get _entries {
    final list =
        LibraryStore.instance.allAnime
            .where((entry) => _status == null || entry.status == _status)
            .where((entry) => entry.matches(_search.text))
            .toList()
          ..sort((a, b) => a.displayTitle.compareTo(b.displayTitle));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entries = _entries;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('从数据库搜索番剧', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              TextField(
                controller: _search,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search, size: 18),
                  hintText: '输入番剧名',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _filterChip(theme, null, '全部'),
                  for (final status in AnimeStatus.tabOrder)
                    _filterChip(theme, status, status.label),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '搜索结果 · ${_selected.length} 部已选',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Text(
                          '没有找到匹配的番剧',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          final checked = _selected.contains(entry.key);
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: SizedBox(
                                width: 32,
                                height: 44,
                                child: EntryCover(url: entry.coverSource),
                              ),
                            ),
                            title: Text(
                              entry.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${entry.status.label}${entry.airYear > 0 ? ' · ${entry.airYear}' : ''}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            trailing: Checkbox(
                              value: checked,
                              onChanged: (_) => setState(() {
                                if (checked) {
                                  _selected.remove(entry.key);
                                } else {
                                  _selected.add(entry.key);
                                }
                              }),
                            ),
                            onTap: () => setState(() {
                              if (checked) {
                                _selected.remove(entry.key);
                              } else {
                                _selected.add(entry.key);
                              }
                            }),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '已选 ${_selected.length} 部',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(_selected.toList()),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChip(ThemeData theme, AnimeStatus? status, String label) {
    final selected = _status == status;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      visualDensity: VisualDensity.compact,
      labelStyle: theme.textTheme.labelSmall,
      onSelected: (_) => setState(() => _status = status),
    );
  }
}

/// 先选一部已关联番剧，再挑它的一条简评气泡。
class _ReviewImportDialog extends StatefulWidget {
  const _ReviewImportDialog({required this.animes});

  final List<AnimeEntry> animes;

  @override
  State<_ReviewImportDialog> createState() => _ReviewImportDialogState();
}

class _ReviewImportDialogState extends State<_ReviewImportDialog> {
  late String _animeKey = widget.animes.first.key;
  ReviewBubble? _selected;

  AnimeEntry get _anime =>
      widget.animes.firstWhere((entry) => entry.key == _animeKey);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reviews = _anime.sortedReviews;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('导入简评', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                '选择一部已关联番剧，再挑一条简评',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              InputDecorator(
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.movie_outlined, size: 18),
                  border: OutlineInputBorder(),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _animeKey,
                    isExpanded: true,
                    isDense: true,
                    items: [
                      for (final entry in widget.animes)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(
                            entry.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _animeKey = value;
                        _selected = null;
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: reviews.isEmpty
                    ? Center(
                        child: Text(
                          '这部番还没有简评',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: reviews.length,
                        itemBuilder: (context, index) {
                          final bubble = reviews[index];
                          final selected =
                              _selected?.id == bubble.id &&
                              _selected?.text == bubble.text;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setState(() => _selected = bubble),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: selected
                                      ? colors.primaryContainer
                                      : colors.surfaceContainerLow,
                                  border: Border.all(
                                    color: selected
                                        ? colors.primary
                                        : colors.outlineVariant,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          bubble.date,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                        const Spacer(),
                                        if (selected)
                                          Icon(
                                            Icons.check_circle,
                                            size: 16,
                                            color: colors.primary,
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      bubble.text,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '一次导入一条，追加到正文末尾',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _selected == null
                        ? null
                        : () => Navigator.of(context).pop(
                            _ReviewImport(entry: _anime, bubble: _selected!),
                          ),
                    child: const Text('导入到正文'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FieldPill extends StatelessWidget {
  const _FieldPill({
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: colors.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(
              '$label · ',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnimeMultiField extends StatelessWidget {
  const _AnimeMultiField({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.movie_outlined,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Text(
              '番剧 · ',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            Flexible(
              child: Text(
                count == 0 ? '不关联' : '已关联 $count 部',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ),
            Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageThumb extends StatelessWidget {
  const _ImageThumb({
    required this.path,
    required this.onTap,
    required this.onRemove,
  });

  final String path;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              child: Image.file(
                File(path),
                width: 96,
                height: 96,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => Container(
                  width: 96,
                  height: 96,
                  color: colors.surfaceContainerHighest,
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 2,
          top: 2,
          child: InkWell(
            onTap: onRemove,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                color: Colors.black54,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.close, size: 14, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}

class _AddImageTile extends StatelessWidget {
  const _AddImageTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.add_photo_alternate_outlined,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 4),
            Text(
              '添加图片',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
