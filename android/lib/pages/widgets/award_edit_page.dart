import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/widgets/award_project.dart';
import 'package:acg_diary/pages/widgets/widget_anime_picker.dart';
import 'package:acg_diary/pages/widgets/widget_cover_tile.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/widgets/widget_cover_service.dart';

enum _AwardRowAction { rename, sort, delete }

/// 最佳盘点编辑页：一行一个奖项，点整行添加/替换，三点菜单收排序/改名/删除。
class AwardEditPage extends StatefulWidget {
  const AwardEditPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<AwardEditPage> createState() => _AwardEditPageState();
}

class _AwardEditPageState extends State<AwardEditPage> {
  AwardProject? _project;
  bool _sorting = false;

  @override
  void initState() {
    super.initState();
    _project = WidgetStore.instance.awardProjectById(widget.projectId);
    WidgetStore.instance.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    WidgetStore.instance.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    setState(() {
      _project =
          WidgetStore.instance.awardProjectById(widget.projectId) ?? _project;
    });
  }

  void _commit(AwardProject project) {
    setState(() => _project = project);
    WidgetStore.instance.saveAwardProject(project);
  }

  List<AwardItem> get _awards => _project?.awards ?? const [];

  void _saveAwards(List<AwardItem> awards) {
    final project = _project;
    if (project == null) return;
    _commit(project.copyWith(awards: awards));
  }

  /// 点整行：未填=添加，已填=替换。搜索番剧 / 本地图片两个 tab。
  Future<void> _pickWinner(int index) async {
    final project = _project;
    if (project == null || _sorting) return;
    final awards = project.awards;
    if (index < 0 || index >= awards.length) return;
    final pick = await showDialog<_WinnerPick>(
      context: context,
      builder: (_) => WinnerPickerDialog(
        title: awards[index].title,
        isAdded: (id) => awards.any(
          (a) => a.bangumiId == id && a.id != awards[index].id,
        ),
      ),
    );
    if (pick == null || !mounted) return;

    String coverPath = '';
    String coverUrl = '';
    String animeTitle = '';
    int bangumiId = 0;
    if (pick.anime != null) {
      final item = pick.anime!;
      coverUrl = item.images['large'] ?? item.images['common'] ?? '';
      coverPath = await WidgetCoverService.cacheRemote(
        coverUrl,
        prefix: 'award',
      );
      animeTitle = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
      bangumiId = item.id;
    } else if (pick.localPath != null) {
      coverPath = pick.localPath!;
      // 本地图片没有番剧名：留空。
    }
    if (!mounted) return;
    final current = _project;
    if (current == null) return;
    final updated = [
      for (var i = 0; i < current.awards.length; i++)
        i == index
            ? current.awards[i].copyWith(
                animeTitle: animeTitle,
                coverPath: coverPath,
                coverUrl: coverUrl,
                bangumiId: bangumiId,
              )
            : current.awards[i],
    ];
    _saveAwards(updated);
  }

  Future<void> _addAward() async {
    final project = _project;
    if (project == null) return;
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加奖项'),
        content: SizedBox(
          width: 300,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 20,
            decoration: const InputDecoration(hintText: '奖项名，如 最佳女主'),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    final trimmed = title?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    _saveAwards([
      ...project.awards,
      AwardItem(
        id: 'award-${DateTime.now().microsecondsSinceEpoch}',
        title: trimmed,
      ),
    ]);
  }

  Future<void> _rowAction(int index, _AwardRowAction action) async {
    final awards = _awards;
    if (index < 0 || index >= awards.length) return;
    final award = awards[index];
    switch (action) {
      case _AwardRowAction.sort:
        setState(() => _sorting = true);
      case _AwardRowAction.delete:
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('删除这个奖项？'),
            content: Text('「${award.title}」会被删除。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        _saveAwards([
          for (var i = 0; i < awards.length; i++) if (i != index) awards[i],
        ]);
      case _AwardRowAction.rename:
        final controller = TextEditingController(text: award.title);
        final title = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('修改奖项名'),
            content: SizedBox(
              width: 300,
              child: TextField(
                controller: controller,
                autofocus: true,
                maxLength: 20,
                onSubmitted: (value) => Navigator.of(context).pop(value),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(controller.text),
                child: const Text('保存'),
              ),
            ],
          ),
        );
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => controller.dispose(),
        );
        final trimmed = title?.trim() ?? '';
        if (trimmed.isEmpty || !mounted) return;
        _saveAwards([
          for (var i = 0; i < awards.length; i++)
            i == index ? awards[i].copyWith(title: trimmed) : awards[i],
        ]);
    }
  }

  void _onReorder(int oldIndex, int newIndex) {
    if (!_sorting) return;
    final awards = List<AwardItem>.of(_awards);
    if (oldIndex < 0 || oldIndex >= awards.length) return;
    final item = awards.removeAt(oldIndex);
    awards.insert(newIndex, item);
    _saveAwards(awards);
  }

  void _openPoster() {
    final project = _project;
    if (project == null) return;
    context.pushNamed('/tab/widgets/awards/${project.id}/poster');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final project = _project;
    if (project == null) {
      return Scaffold(
        appBar: SysAppBar(needTopOffset: false),
        body: const Center(child: LoadingIndicator()),
      );
    }
    final awards = project.awards;
    return Scaffold(
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 72,
        title: Text(
          project.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _sorting
                ? TextButton(onPressed: () => setState(() => _sorting = false), child: const Text('取消'))
                : FilledButton.tonalIcon(
                    onPressed: _openPoster,
                    icon: const Icon(Icons.image_outlined, size: 18),
                    label: const Text('海报预览'),
                  ),
          ),
          if (_sorting)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: () => setState(() => _sorting = false),
                child: const Text('完成'),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: awards.isEmpty
                  ? Center(
                      child: Text(
                        '还没有奖项',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                      itemCount: awards.length,
                      onReorderItem: _onReorder,
                      itemBuilder: (context, index) {
                        final award = awards[index];
                        return _AwardRow(
                          key: ValueKey(award.id),
                          award: award,
                          index: index,
                          sorting: _sorting,
                          onTap: _sorting ? null : () => _pickWinner(index),
                          onAction: (action) => _rowAction(index, action),
                        );
                      },
                    ),
            ),
            if (!_sorting)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _addAward,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('添加奖项'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 一行奖项。排序模式下显示六点把手、三点隐藏、整行不可点。
class _AwardRow extends StatelessWidget {
  const _AwardRow({
    required super.key,
    required this.award,
    required this.index,
    required this.sorting,
    required this.onTap,
    required this.onAction,
  });

  final AwardItem award;
  final int index;
  final bool sorting;
  final VoidCallback? onTap;
  final ValueChanged<_AwardRowAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final barColor = award.hasWinner
        ? const Color(0xFFD85A30)
        : colors.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 6, 0),
            child: SizedBox(
              height: 60,
              child: Row(
                children: [
                  if (sorting)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ReorderableDragStartListener(
                        index: index,
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Container(width: 6, height: 26, color: barColor),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 84,
                    child: Text(
                      award.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: award.hasWinner
                        ? Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: SizedBox(
                                  width: 28,
                                  height: 38,
                                  child: WidgetCoverTile(
                                    path: award.coverPath,
                                    url: award.coverUrl,
                                    iconSize: 18,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  award.animeTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Text(
                            '尚未添加',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                  ),
                  if (!sorting)
                    PopupMenuButton<_AwardRowAction>(
                      tooltip: '更多',
                      position: PopupMenuPosition.under,
                      onSelected: onAction,
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: _AwardRowAction.rename,
                          child: Text('修改奖项名'),
                        ),
                        PopupMenuItem(
                          value: _AwardRowAction.sort,
                          child: Text('排序'),
                        ),
                        PopupMenuDivider(),
                        PopupMenuItem(
                          value: _AwardRowAction.delete,
                          child: Text('删除'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 添加/替换弹窗的返回值：二选一。
class _WinnerPick {
  const _WinnerPick({this.anime, this.localPath});

  final BangumiItem? anime;
  final String? localPath;
}

/// 选得奖番剧：搜索番剧 / 本地图片两个 tab。
class WinnerPickerDialog extends StatefulWidget {
  const WinnerPickerDialog({
    super.key,
    required this.title,
    required this.isAdded,
  });

  final String title;
  final bool Function(int bangumiId) isAdded;

  @override
  State<WinnerPickerDialog> createState() => _WinnerPickerDialogState();
}

class _WinnerPickerDialogState extends State<WinnerPickerDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final TextEditingController _controller = TextEditingController();
  List<BangumiItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _lastKeyword = '';
  Timer? _debounce;
  String? _localPath;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final text = value.trim();
    if (text.isEmpty) {
      setState(() {
        _results = const [];
        _searched = false;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(text));
  }

  Future<void> _search(String keyword) async {
    final text = keyword.trim();
    if (text.isEmpty) return;
    _debounce?.cancel();
    setState(() {
      _loading = true;
      _searched = true;
      _lastKeyword = text;
    });
    final page = await BangumiApi.bangumiSearch(text);
    if (!mounted) return;
    if (page == null) {
      setState(() => _loading = false);
      KazumiDialog.showToast(message: '搜索失败，请检查网络或镜像设置');
      return;
    }
    setState(() {
      _results = page.items;
      _loading = false;
    });
  }

  Future<void> _pickLocal() async {
    final path = await pickLocalImagePath();
    if (path == null || !mounted) return;
    setState(() => _localPath = path);
  }

  Future<void> _confirmLocal() async {
    final path = _localPath;
    if (path == null) return;
    final copied = await WidgetCoverService.copyLocalImage(path);
    if (!mounted) return;
    if (copied.isEmpty) {
      KazumiDialog.showToast(message: '复制图片失败');
      return;
    }
    Navigator.of(context).pop(_WinnerPick(localPath: copied));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final height = (MediaQuery.sizeOf(context).height * 0.7).clamp(
      340.0,
      540.0,
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 480,
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择得奖番剧 · ${widget.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              labelColor: colors.primary,
              tabs: const [Tab(text: '搜索番剧'), Tab(text: '本地图片')],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [_buildSearchTab(theme), _buildLocalTab(theme)],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchTab(ThemeData theme) {
    final colors = theme.colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.search,
            style: theme.textTheme.bodyMedium,
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索番剧名',
              prefixIcon: const Icon(Icons.search, size: 18),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: colors.outlineVariant),
              ),
            ),
            onChanged: _onQueryChanged,
            onSubmitted: _search,
          ),
        ),
        Divider(height: 1, color: colors.outlineVariant),
        Expanded(
          child: _loading
              ? const Center(child: LoadingIndicator())
              : !_searched
                  ? _hint(theme, Icons.search, '输入番剧名搜索')
                  : _results.isEmpty
                      ? _hint(theme, Icons.search_off, '没有找到「$_lastKeyword」')
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: _results.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            indent: 14,
                            endIndent: 14,
                          ),
                          itemBuilder: (context, index) {
                            final item = _results[index];
                            final added = widget.isAdded(item.id);
                            final name = item.nameCn.trim().isEmpty
                                ? item.name
                                : item.nameCn;
                            return InkWell(
                              onTap: () => Navigator.of(context).pop(
                                _WinnerPick(anime: item),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Icon(
                                      added ? Icons.check : Icons.add,
                                      size: 17,
                                      color: added
                                          ? colors.primary
                                          : colors.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }

  Widget _buildLocalTab(ThemeData theme) {
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          const Spacer(),
          GestureDetector(
            onTap: _pickLocal,
            child: Container(
              width: 140,
              height: 186,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.outlineVariant),
                image: _localPath == null
                    ? null
                    : DecorationImage(
                        image: FileImage(File(_localPath!)),
                        fit: BoxFit.cover,
                      ),
              ),
              child: _localPath == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 30,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        Text('选择图片', style: theme.textTheme.bodySmall),
                      ],
                    )
                  : null,
            ),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _localPath == null ? null : _confirmLocal,
              child: const Text('确定'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hint(ThemeData theme, IconData icon, String text) {
    final colors = theme.colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 26, color: colors.onSurfaceVariant),
          const SizedBox(height: 8),
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
