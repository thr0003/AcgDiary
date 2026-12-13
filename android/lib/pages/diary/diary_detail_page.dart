import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:path/path.dart' as p;

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/modules/entry/review_bubble.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/diary/diary_images.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/utils/image_decode.dart';
import 'package:acg_diary/utils/kf_date.dart';

/// 日记页：**一套排版，两种状态**。
///
/// 从上到下：大标题 / 日期行 / 正文 / 图片 / 水平线 / 关联带 / 大量留白 /
/// 底部行（`完成于 …` 与 `共 N 字`，贴屏幕最底）。
///
/// 编辑态不再跳到另一个表单页，而是在同一套排版上做加法：
///
/// - 标题、正文变成无边框、字号行高与查看态完全一致的输入框；
/// - 日期行可以点开选日期；
/// - 关联带里的番剧胶囊多出 ×，并多两个描边空槽「关联番剧」「导入简评」；
/// - 图片网格末尾多一格「添加图片」，已有图右上角有移除按钮；
/// - 底部行整条不显示。
///
/// 路由仍是 `/diaryDetail/:diaryId`（二级整页）；新建走 `/diaryEditor/`，
/// 由 `DiaryEditorPage` 转成空白编辑态，落库后同样停在这一页的查看态。
class DiaryDetailPage extends StatefulWidget {
  const DiaryDetailPage({
    super.key,
    this.diaryId = '',
    this.draftDate,
    this.draftAnimeKey,
    this.startEditing = false,
  });

  /// 已有日记的 id；为空表示一篇还没落库的新日记。
  final String diaryId;

  /// 新建时的默认日期（`yyyy-MM-dd`），为空取今天。
  final String? draftDate;

  /// 新建时预先关联的番剧（从番剧详情页「写一篇」进入）。
  final String? draftAnimeKey;

  /// 进来就处于编辑态（新建、或从别处直接改）。
  final bool startEditing;

  @override
  State<DiaryDetailPage> createState() => _DiaryDetailPageState();
}

class _DiaryDetailPageState extends State<DiaryDetailPage> {
  static const int _maxImages = 15;

  /// 输入框空着时的提示文字透明度。
  ///
  /// 直接用 `onSurfaceVariant` 太实，深色主题下几乎和正文同亮度，
  /// 看不出这是「还没写」；压到 0.6 才退成背景里的一层灰。
  /// 浅色主题同理，会从深灰退成浅灰，两边都是「更弱」的方向。
  static const double _hintAlpha = 0.6;

  DiaryEntry? _diary;
  bool _editing = false;
  bool _saving = false;
  bool _confirmingLeave = false;

  late final TextEditingController _title;
  late final TextEditingController _content;
  final FocusNode _contentFocus = FocusNode();

  late DateTime _date;
  late List<String> _animeKeys;
  late List<String> _images;
  late int _startedAt;
  late int _finishedAt;

  /// 进入编辑态时的内容指纹，用来判断「改没改过」。
  String _fingerprint = '';

  /// 本次编辑里新拷进来的图：放弃修改时要删掉，避免留下孤儿文件。
  final Set<String> _addedImages = {};

  /// 本次编辑里从列表移掉的旧图：保存时才真删，放弃修改就留着。
  final Set<String> _pendingDelete = {};

  @override
  void initState() {
    super.initState();
    final existing = widget.diaryId.isEmpty
        ? null
        : LibraryStore.instance.diaryById(widget.diaryId);
    _diary = existing;
    _editing = existing == null || widget.startEditing;

    final initial =
        existing?.dateTime ??
        DateTime.tryParse(widget.draftDate ?? '') ??
        DateTime.now();
    _date = DateTime(initial.year, initial.month, initial.day);
    _animeKeys = existing != null
        ? List<String>.of(existing.linkedAnimeKeys)
        : <String>[
            if ((widget.draftAnimeKey ?? '').isNotEmpty) widget.draftAnimeKey!,
          ];
    _images = List<String>.of(existing?.images ?? const []);
    _startedAt = existing?.startedAt ?? _nowMinute();
    _finishedAt = existing?.finishedAt ?? 0;

    _title = TextEditingController(text: existing?.title ?? '');
    _content = TextEditingController(text: existing?.content ?? '');
    _fingerprint = _draftFingerprint();
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _contentFocus.dispose();
    super.dispose();
  }

  bool get _isDraft => _diary == null;

  static int _nowMinute() {
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
    ).millisecondsSinceEpoch;
  }

  String _draftFingerprint() => [
    _title.text.trim(),
    _content.text,
    formatYmd(_date),
    _animeKeys.join('|'),
    _images.join('|'),
  ].join('\u0001');

  bool get _dirty => _draftFingerprint() != _fingerprint;

  List<AnimeEntry> get _linkedAnimes => [
    for (final key in _animeKeys) ?LibraryStore.instance.animeByKey(key),
  ];

  /// 全屏看图时的文件名前缀：有标题用标题，没有用日期。
  String get _viewerTitle {
    final title = _title.text.trim();
    return title.isEmpty ? formatYmd(_date) : title;
  }

  // ------------------------------------------------------------------ 状态切换

  void _startEdit() {
    setState(() {
      _editing = true;
      _fingerprint = _draftFingerprint();
    });
  }

  /// 回到查看态前把草稿字段还原成库里的值（放弃的修改不残留）。
  void _resetDraftFromDiary() {
    final diary = _diary;
    final initial = diary?.dateTime ?? DateTime.now();
    _date = DateTime(initial.year, initial.month, initial.day);
    _animeKeys = List<String>.of(diary?.linkedAnimeKeys ?? const []);
    _images = List<String>.of(diary?.images ?? const []);
    _startedAt = diary?.startedAt ?? _nowMinute();
    _finishedAt = diary?.finishedAt ?? 0;
    _title.text = diary?.title ?? '';
    _content.text = diary?.content ?? '';
    _fingerprint = _draftFingerprint();
  }

  Future<void> _tryLeaveEdit() async {
    if (_confirmingLeave) return;
    if (!_dirty) {
      _leaveEdit();
      return;
    }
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
    _leaveEdit();
  }

  void _leaveEdit() {
    for (final path in _addedImages) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
    _addedImages.clear();
    _pendingDelete.clear();
    if (_isDraft) {
      // 还没落库的日记没有可回的查看态，直接退回上一页。
      context.pop();
      return;
    }
    setState(() {
      _resetDraftFromDiary();
      _editing = false;
    });
  }

  // ------------------------------------------------------------------ 编辑操作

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

  Future<void> _pickAnimes() async {
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (context) => _AnimePickerDialog(initial: _animeKeys),
    );
    if (picked == null || !mounted) return;
    setState(() => _animeKeys = picked);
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
    setState(() {
      _images = [..._images, ...added];
      _addedImages.addAll(added);
    });
    if (added.isEmpty) {
      KazumiDialog.showToast(message: '没有添加成功');
    }
  }

  /// 只从列表里摘掉：本次新加的图当场删文件，本来就有的等保存时才删。
  void _removeImage(String path) {
    setState(() => _images = List<String>.of(_images)..remove(path));
    if (_addedImages.remove(path)) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    } else {
      _pendingDelete.add(path);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final title = _title.text.trim();
    final content = _content.text;
    if (title.isEmpty && content.trim().isEmpty && _images.isEmpty) {
      KazumiDialog.showToast(message: '标题、正文和图片都是空的，先写点什么');
      return;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      // 写完时间只写一次：第一次保存时定下来，之后再改不再覆盖。
      final finishedAt = _finishedAt != 0 ? _finishedAt : _nowMinute();
      final diary =
          (_diary ??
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
      for (final path in _pendingDelete) {
        try {
          final file = File(path);
          if (file.existsSync()) file.deleteSync();
        } catch (_) {}
      }
      _pendingDelete.clear();
      _addedImages.clear();
      if (!mounted) return;
      setState(() {
        _diary = saved;
        _resetDraftFromDiary();
        _editing = false;
      });
      KazumiDialog.showToast(message: '已保存');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
    return PopScope(
      // 编辑态拦一手返回手势：改过就确认，没改直接回查看态。
      canPop: !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _editing) _tryLeaveEdit();
      },
      child: Scaffold(
        appBar: _appBar(context),
        body: diary == null && !_editing
            ? _missing(context)
            : _pageBody(context),
      ),
    );
  }

  PreferredSizeWidget _appBar(BuildContext context) {
    if (_editing) {
      return SysAppBar(
        leading: IconButton(
          tooltip: '退出编辑',
          onPressed: _tryLeaveEdit,
          icon: const Icon(Icons.close),
        ),
        title: Text(_isDraft ? '写日记' : '日记'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 4),
            child: FilledButton.tonal(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(64, 34),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('保存'),
            ),
          ),
          if (!_isDraft) _moreButton(),
          const SizedBox(width: 4),
        ],
      );
    }
    return SysAppBar(
      title: const Text('日记'),
      actions: [
        IconButton(
          tooltip: '编辑',
          onPressed: _startEdit,
          icon: const Icon(Icons.edit_outlined),
        ),
        _moreButton(),
      ],
    );
  }

  Widget _moreButton() {
    return KazumiMoreButton(
      menuChildren: [
        KazumiMenuItem(
          label: '删除',
          leadingIcon: const Icon(Icons.delete_outline),
          destructive: true,
          onPressed: _delete,
        ),
      ],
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

  Widget _pageBody(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final animes = _linkedAnimes;
    // 关联带（水平线下面那一条）：查看态靠「有关联番剧」出现，
    // 编辑态永远出现（否则没有入口去加番剧）。
    final showBand = animes.isNotEmpty || _editing;

    return SafeArea(
      top: false,
      // 用 sliver 而不是 `SingleChildScrollView` + `Column` + `Spacer`：
      // 滚动子节点的高度上限是无限的，`Column` 里放 `Spacer` 会直接触
      // 「non-zero flex but incoming height constraints are unbounded」断言，
      // 整页白屏 / 卡死。`SliverFillRemaining` 负责吃掉剩下的可视高度。
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  // 与原来同一档阅读宽度，宽屏上不拉成一整行。
                  // 底注两端也贴着这条 760 的边界，不跟着窗口宽度跑。
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _titleBlock(context),
                      const SizedBox(height: 10),
                      _dateRow(context),
                      const SizedBox(height: 16),
                      _bodyBlock(context),
                      if (_editing || _images.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _imagesBlock(context),
                      ],
                      if (showBand) ...[
                        const SizedBox(height: 24),
                        Divider(height: 1, color: colors.outlineVariant),
                        const SizedBox(height: 14),
                        _animeBand(context, animes),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 底注：吃掉剩下的可视高度，再对齐到底边。内容超过一屏时
          // 剩余高度为 0，它就紧接在内容后面，滚到底才看到。
          if (!_editing)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverFillRemaining(
                hasScrollBody: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: _footerRow(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 最底部一行：左边「完成于 …」，右边「共 N 字」，同一字号同一灰阶。
  /// 内容不足一屏时被 `Spacer` 顶到屏幕最底下。
  Widget _footerRow(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final meta = _metaLine;
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Row(
        children: [
          Text(meta, style: style),
          const Spacer(),
          Text('共 $_wordCount 字', style: style),
        ],
      ),
    );
  }

  /// 日期行：`图标 + 日期`（查看态后面跟图片数，编辑态跟一个下拉箭头）。
  ///
  /// 两态的行高、左边起点完全一致——编辑态只多一个不占位的 `InkWell`。
  Widget _dateRow(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.event_outlined, size: 14, color: colors.primary),
        const SizedBox(width: 6),
        Text(
          '${fullDateLabel(_date)} ${weekdayLabel(_date.weekday)}',
          style: theme.textTheme.labelMedium?.copyWith(color: colors.primary),
        ),
        if (_editing) ...[
          const SizedBox(width: 4),
          Icon(Icons.arrow_drop_down, size: 16, color: colors.primary),
        ] else if (_images.isNotEmpty) ...[
          const SizedBox(width: 10),
          Icon(
            Icons.photo_library_outlined,
            size: 14,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Text(
            '${_images.length}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    if (!_editing) return label;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: _pickDate,
      // 不要 padding：加了就会把日期往右下推几个像素。
      child: label,
    );
  }

  Widget _titleBlock(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w600,
      height: 1.3,
    );
    // Text 与无边框 TextField 用同一份 strut，逐行行高严格对齐。
    final strut = style == null
        ? null
        : StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    if (!_editing) {
      return Text(
        _diary?.displayTitle ?? '',
        style: style,
        strutStyle: strut,
      );
    }
    return TextField(
      controller: _title,
      autofocus: _isDraft,
      maxLines: null,
      textInputAction: TextInputAction.next,
      style: style,
      strutStyle: strut,
      textAlignVertical: TextAlignVertical.top,
      onSubmitted: (_) => _contentFocus.requestFocus(),
      decoration: InputDecoration.collapsed(
        hintText: '标题',
        hintStyle: style?.copyWith(
          color: colors.onSurfaceVariant.withValues(alpha: _hintAlpha),
        ),
      ),
    );
  }

  /// 水平线下面的关联带：已有番剧（浅底胶囊）+ 两个空槽入口。
  ///
  /// 三个东西是同一种胶囊外形、塞进同一个 `Wrap`，所以放不下时会一起换行，
  /// 不会出现「胶囊一行、按钮又一行」。有底色 = 已经有了，只有描边 = 还可以加。
  Widget _animeBand(BuildContext context, List<AnimeEntry> animes) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in animes)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: InputChip(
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
              deleteIconColor: colors.onSurfaceVariant,
              onDeleted: _editing
                  ? () => setState(() {
                      _animeKeys = List<String>.of(_animeKeys)
                        ..remove(entry.key);
                    })
                  : null,
              onPressed: _editing
                  ? _pickAnimes
                  : () => context.pushNamed(
                      '/animeDetail/',
                      arguments: AnimeDetailArgs(key: entry.key),
                    ),
            ),
          ),
        if (_editing) ...[
          _emptySlot(icon: Icons.add, label: '关联番剧', onTap: _pickAnimes),
          // 没有番剧就没有简评可选，这一格直接不出现。
          if (animes.isNotEmpty)
            _emptySlot(
              icon: Icons.playlist_add,
              label: '导入简评',
              onTap: _importReview,
            ),
        ],
      ],
    );
  }

  /// 描边空槽按钮（「关联番剧」「导入简评」）。
  Widget _emptySlot({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return _EmptySlotButton(icon: icon, label: label, onTap: onTap);
  }

  Widget _bodyBlock(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.bodyMedium?.copyWith(height: 1.85);
    final strut = style == null
        ? null
        : StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    if (!_editing) {
      final content = _diary?.content ?? '';
      if (content.trim().isEmpty) {
        return Text(
          '这篇日记没有正文',
          style: style?.copyWith(color: colors.onSurfaceVariant),
          strutStyle: strut,
        );
      }
      // 可选中复制；长文行高放到 1.85，跨行不挤在一起。
      return SelectableText(content, style: style, strutStyle: strut);
    }
    return TextField(
      controller: _content,
      focusNode: _contentFocus,
      // 最小 1 行：空正文在编辑态也只有一个行高，和查看态的占位文案等高，
      // 图片块不会被往下推。
      minLines: 1,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      style: style,
      strutStyle: strut,
      textAlignVertical: TextAlignVertical.top,
      decoration: InputDecoration.collapsed(
        hintText: '今天看了什么、想了什么…',
        hintStyle: style?.copyWith(
          color: colors.onSurfaceVariant.withValues(alpha: _hintAlpha),
        ),
      ),
    );
  }

  Widget _imagesBlock(BuildContext context) {
    if (!_editing) {
      return DiaryImageGrid(
        paths: _images,
        title: _diary?.displayTitle ?? formatYmd(_date),
      );
    }
    final colors = Theme.of(context).colorScheme;
    if (_images.isEmpty) {
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _addImages,
        child: Container(
          height: 76,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.add_photo_alternate_outlined,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(
                '添加图片',
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        const columns = 3;
        final cell = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var i = 0; i < _images.length; i++)
              SizedBox(
                width: cell,
                height: cell,
                child: _EditImageTile(
                  path: _images[i],
                  onTap: () => DiaryImageViewer.open(
                    context,
                    paths: List<String>.of(_images),
                    initialIndex: i,
                    title: _viewerTitle,
                  ),
                  onRemove: () => _removeImage(_images[i]),
                ),
              ),
            if (_images.length < _maxImages)
              SizedBox(
                width: cell,
                height: cell,
                child: _AddImageTile(onTap: _addImages),
              ),
          ],
        );
      },
    );
  }

  /// 底注：只写「完成于 …」，用的是第一次保存时定下的写完时间
  /// （之后再编辑也不覆盖）。早期日记没有写完时间，左边留空。
  String get _metaLine {
    final finished = _diary?.finishedAtTime;
    if (finished == null) return '';
    return '完成于 ${formatDateTimeMinute(finished)}';
  }

  /// 字数：去掉所有空白字符后按字符数算，中文、标点、英文各算一个。
  int get _wordCount =>
      (_diary?.content ?? '').replaceAll(RegExp(r'\s+'), '').length;
}

class _ReviewImport {
  const _ReviewImport({required this.entry, required this.bubble});

  final AnimeEntry entry;
  final ReviewBubble bubble;
}

/// 关联带里的空槽按钮。
///
/// 关键在于**不要把边框画在 chip 外面**：`InputChip` 的组件盒子比它实际画出来
/// 的胶囊高 8–9px（`MaterialTapTargetSize.padded` 凑 48 最小点击区的透明留白）。
/// 用 `CustomPaint` 在外面描边，描出来的是整个盒子，于是虚线框永远比实心胶囊
/// 高出一圈；差值还随字号、密度变，没法靠常数补。
///
/// 所以这里让 chip 自己画 `side`：边框必然落在它自己的形状上，高度、圆角、
/// 边框粗细与旁边的实心胶囊逐像素一致。代价是画不了虚线（`BorderSide` 不支持），
/// 换成 1px 实线：和本页「添加图片」那个空槽是同一种语言。
class _EmptySlotButton extends StatelessWidget {
  const _EmptySlotButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InputChip(
      avatar: Icon(icon, size: 14, color: colors.primary),
      label: Text(label),
      labelStyle: theme.textTheme.labelSmall?.copyWith(
        color: colors.primary,
      ),
      visualDensity: VisualDensity.compact,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      // 与实心胶囊的默认 side 同色同宽，只有底色透明，看起来就是「空槽」。
      side: BorderSide(color: colors.outlineVariant),
      onPressed: onTap,
    );
  }
}

/// 编辑态的一张图：整块可点开全屏，右上角叉号移除。
class _EditImageTile extends StatelessWidget {
  const _EditImageTile({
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              child: LayoutBuilder(
                // 编辑格子边长一百出头，别按原图分辨率解码。
                builder: (context, box) => Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: imageDecodeWidth(context, box.maxWidth),
                  errorBuilder: (context, error, stackTrace) => ColoredBox(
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
            right: 4,
            top: 4,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onRemove,
                child: const Padding(
                  padding: EdgeInsets.all(3),
                  child: Icon(Icons.close, size: 14, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 编辑态的「添加图片」格子：与图片同尺寸。
class _AddImageTile extends StatelessWidget {
  const _AddImageTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.add_photo_alternate_outlined,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 4),
            Text(
              '添加',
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
