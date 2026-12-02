import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/widgets/award_project.dart';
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

  /// 点整行：未填=添加，已填=替换。弹出 Bangumi 搜索列表选番。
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

    final item = pick.anime;
    final coverUrl = item.images['large'] ?? item.images['common'] ?? '';
    final coverPath = await WidgetCoverService.cacheRemote(
      coverUrl,
      prefix: 'award',
    );
    final animeTitle = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
    final bangumiId = item.id;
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
    context.pushNamed('/awards/${project.id}/poster');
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
                    KazumiMoreButton(
                      menuChildren: [
                        KazumiMenuItem(
                          label: '修改奖项名',
                          onPressed: () => onAction(_AwardRowAction.rename),
                        ),
                        KazumiMenuItem(
                          label: '排序',
                          onPressed: () => onAction(_AwardRowAction.sort),
                        ),
                        const KazumiMenuDivider(),
                        KazumiMenuItem(
                          label: '删除',
                          destructive: true,
                          onPressed: () => onAction(_AwardRowAction.delete),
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

/// 选番弹窗的返回值。
///
/// 只能是一条 Bangumi 条目：本软件的「导入本地图片」只留给日记，
/// 盘点里的封面一律走 Bangumi（原来那个「本地图片」tab 已删）。
class _WinnerPick {
  const _WinnerPick({required this.anime});

  final BangumiItem anime;
}

/// 选得奖番剧的弹窗：纯搜索列表，点一下即选中。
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

class _WinnerPickerDialogState extends State<WinnerPickerDialog> {
  final TextEditingController _controller = TextEditingController();
  List<BangumiItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _lastKeyword = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            Expanded(child: _buildSearchTab(theme)),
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
