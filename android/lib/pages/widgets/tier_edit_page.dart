import 'dart:io';

import 'package:flutter/material.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/widgets/tier_list_project.dart';
import 'package:acg_diary/pages/widgets/widget_anime_picker.dart';
import 'package:acg_diary/pages/widgets/widget_cover_tile.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/widgets/widget_cover_service.dart';

/// 从夯到拉编辑页：五档彩色卡片 + 备选池，封面可跨档 / 档内任意位置拖动。
class TierEditPage extends StatefulWidget {
  const TierEditPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<TierEditPage> createState() => _TierEditPageState();
}

class _TierEditPageState extends State<TierEditPage> {
  static const double _coverWidth = 66;

  /// 封面与行等高，行内不再留上下缝；图片按封面比例居中裁切（BoxFit.cover）。
  static const double _coverHeight = 96;

  static const double _rowHeight = 96;

  /// 卡片之间的实缝。以前这里塞的是 14px 宽的落点槽，缝宽了就难看，
  /// 现在落点按指针横坐标实时算（见 [_TierItemsArea]），缝只负责好看。
  static const double _cellGap = 4;

  TierListProject? _project;

  @override
  void initState() {
    super.initState();
    _project = WidgetStore.instance.tierListById(widget.projectId);
    WidgetStore.instance.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    WidgetStore.instance.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    final latest = WidgetStore.instance.tierListById(widget.projectId);
    if (latest != null && identical(latest, _project)) return;
    setState(() => _project = latest);
  }

  void _commit(List<TierGroup> tiers, {List<TierItem>? pool}) {
    final project = _project;
    if (project == null) return;
    final next = project.copyWith(tiers: tiers, pool: pool ?? project.pool);
    setState(() => _project = next);
    WidgetStore.instance.saveTierList(next);
  }

  // ------------------------------------------------------------ 拖动

  /// 把某张卡片移动到 [targetTierId]（空串 = 备选池）的第 [index] 位。
  void _moveItem(String itemId, String targetTierId, int index) {
    final project = _project;
    if (project == null) return;
    final tiers = [for (final group in project.tiers) group.copyWith(items: [...group.items])];
    final pool = [...project.pool];

    TierItem? moved;
    for (final group in tiers) {
      final at = group.items.indexWhere((item) => item.id == itemId);
      if (at >= 0) {
        moved = group.items.removeAt(at);
        break;
      }
    }
    if (moved == null) {
      final at = pool.indexWhere((item) => item.id == itemId);
      if (at >= 0) moved = pool.removeAt(at);
    }
    if (moved == null) return;

    if (targetTierId.isEmpty) {
      final at = index.clamp(0, pool.length);
      pool.insert(at, moved);
      _commit(tiers, pool: pool);
      return;
    }
    final targetIndex = tiers.indexWhere((group) => group.id == targetTierId);
    if (targetIndex < 0) return;
    final target = tiers[targetIndex];
    final at = index.clamp(0, target.items.length);
    target.items.insert(at, moved);
    _commit(tiers, pool: pool);
  }

  // ------------------------------------------------------------ 档位操作

  Future<String?> _askText({
    required String title,
    String initial = '',
    String hint = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 300,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 20,
            decoration: InputDecoration(hintText: hint),
            onSubmitted: (text) => Navigator.of(context).pop(text),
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
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _renameTier(TierGroup group) async {
    final name = await _askText(
      title: '档位名称',
      initial: group.name,
      hint: '例如 夯',
    );
    if (name == null || !mounted) return;
    final project = _project;
    if (project == null) return;
    final tiers = [
      for (final item in project.tiers)
        item.id == group.id ? item.copyWith(name: name) : item,
    ];
    _commit(tiers);
  }

  Future<void> _pickColor(TierGroup group) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('档位颜色'),
        content: SizedBox(
          width: 260,
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final value in tierColorPalette)
                InkWell(
                  onTap: () => Navigator.of(context).pop(value),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Color(value),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: value == group.colorValue
                            ? Theme.of(context).colorScheme.onSurface
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final project = _project;
    if (project == null) return;
    final tiers = [
      for (final item in project.tiers)
        item.id == group.id ? item.copyWith(colorValue: picked) : item,
    ];
    _commit(tiers);
  }

  void _insertTierBelow(TierGroup group) {
    final project = _project;
    if (project == null) return;
    final tiers = [...project.tiers];
    final index = tiers.indexWhere((item) => item.id == group.id);
    final color = tierColorPalette[tiers.length % tierColorPalette.length];
    tiers.insert(
      index < 0 ? tiers.length : index + 1,
      TierGroup(
        id: 'tier-${DateTime.now().microsecondsSinceEpoch}',
        name: '新档位',
        colorValue: color,
      ),
    );
    _commit(tiers);
  }

  void _deleteTier(TierGroup group) {
    final project = _project;
    if (project == null) return;
    final tiers = [
      for (final item in project.tiers)
        if (item.id != group.id) item,
    ];
    // 删档时里面的番剧退回备选池。
    final pool = [...project.pool, ...group.items];
    _commit(tiers, pool: pool);
  }

  // ------------------------------------------------------------ 备选

  bool _isAdded(int bangumiId) {
    final project = _project;
    if (project == null) return false;
    for (final item in project.pool) {
      if (item.bangumiId == bangumiId) return true;
    }
    for (final group in project.tiers) {
      for (final item in group.items) {
        if (item.bangumiId == bangumiId) return true;
      }
    }
    return false;
  }

  Future<void> _addAnimeToPool(BangumiItem item) async {
    final project = _project;
    if (project == null) return;
    final url = item.images['large'] ?? item.images['common'] ?? '';
    final path = await WidgetCoverService.cacheRemote(url, prefix: 'tier');
    final title = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
    final entry = TierItem(
      id: 'item-${DateTime.now().microsecondsSinceEpoch}',
      title: title,
      imagePath: path,
      imageUrl: url,
      bangumiId: item.id,
    );
    if (!mounted) return;
    _commit(project.tiers, pool: [...project.pool, entry]);
  }

  Future<void> _addLocalImage(String source) async {
    final path = await WidgetCoverService.copyLocalImage(source);
    if (path.isEmpty) {
      KazumiDialog.showToast(message: '复制图片失败');
      return;
    }
    final entry = TierItem(
      id: 'item-${DateTime.now().microsecondsSinceEpoch}',
      title: '',
      imagePath: path,
      kind: TierItemKind.local,
    );
    if (!mounted) return;
    final project = _project;
    if (project == null) return;
    _commit(project.tiers, pool: [...project.pool, entry]);
  }

  Future<void> _showAddSheet() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AddItemDialog(
        isAdded: _isAdded,
        onPickAnime: _addAnimeToPool,
        onPickLocal: _addLocalImage,
      ),
    );
  }

  Future<void> _showItemActions(TierItem item, String fromTierId) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(
          item.title.isEmpty ? '这张图片' : item.title,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        children: [
          if (fromTierId.isNotEmpty)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop('pool'),
              child: const Text('移回备选'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('remove'),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    final project = _project;
    if (project == null) return;
    if (action == 'pool') {
      _moveItem(item.id, '', project.pool.length);
      return;
    }
    final tiers = [
      for (final group in project.tiers)
        group.copyWith(
          items: group.items.where((entry) => entry.id != item.id).toList(),
        ),
    ];
    _commit(
      tiers,
      pool: project.pool.where((entry) => entry.id != item.id).toList(),
    );
  }

  // ------------------------------------------------------------ 界面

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
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = (constraints.maxWidth - 32).clamp(0.0, 1100.0);
            final inset = (constraints.maxWidth - contentWidth) / 2;
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final group in project.tiers) ...[
                    _TierRow(
                      group: group,
                      rowHeight: _rowHeight,
                      coverWidth: _coverWidth,
                      coverHeight: _coverHeight,
                      gap: _cellGap,
                      onAccept: (itemId, index) =>
                          _moveItem(itemId, group.id, index),
                      onRename: () => _renameTier(group),
                      onChangeColor: () => _pickColor(group),
                      onInsertBelow: () => _insertTierBelow(group),
                      onDelete: () => _deleteTier(group),
                      onItemTap: (item) => _showItemActions(item, group.id),
                    ),
                    const SizedBox(height: 4),
                  ],
                  const SizedBox(height: 14),
                  _PoolSection(
                    pool: project.pool,
                    coverWidth: _coverWidth,
                    coverHeight: _coverHeight,
                    onAccept: (itemId, index) => _moveItem(itemId, '', index),
                    onAdd: _showAddSheet,
                    onItemTap: (item) => _showItemActions(item, ''),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TierRow extends StatelessWidget {
  const _TierRow({
    required this.group,
    required this.rowHeight,
    required this.coverWidth,
    required this.coverHeight,
    required this.gap,
    required this.onAccept,
    required this.onRename,
    required this.onChangeColor,
    required this.onInsertBelow,
    required this.onDelete,
    required this.onItemTap,
  });

  final TierGroup group;
  final double rowHeight;
  final double coverWidth;
  final double coverHeight;
  final double gap;
  final void Function(String itemId, int index) onAccept;
  final VoidCallback onRename;
  final VoidCallback onChangeColor;
  final VoidCallback onInsertBelow;
  final VoidCallback onDelete;
  final void Function(TierItem item) onItemTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelColor = Color(group.colorValue);
    return SizedBox(
      height: rowHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 行首色块：从夯到拉整页直角，不做圆角。
          InkWell(
            onTap: onRename,
            child: Container(
              width: 96,
              color: labelColor,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                group.name,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Expanded(
            child: Container(
              color: colors.surfaceContainerLow,
              padding: const EdgeInsets.fromLTRB(3, 0, 2, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _TierItemsArea(
                      items: group.items,
                      coverWidth: coverWidth,
                      coverHeight: coverHeight,
                      gap: gap,
                      onAccept: onAccept,
                      onItemTap: onItemTap,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '档位操作',
                    position: PopupMenuPosition.under,
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                    icon: Icon(
                      Icons.more_vert,
                      color: colors.onSurfaceVariant,
                    ),
                    onSelected: (value) {
                      switch (value) {
                        case 'color':
                          onChangeColor();
                        case 'insert':
                          onInsertBelow();
                        case 'delete':
                          onDelete();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'color', child: Text('改颜色')),
                      PopupMenuItem(value: 'insert', child: Text('下方插入')),
                      PopupMenuDivider(),
                      PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一行里的封面区：整块都是落点，插到第几位由指针横坐标实时算。
///
/// 以前是「每两张封面之间塞一个 14px 的 DragTarget」：缝宽了不好看，
/// 缝窄了又难对准，鼠标斜着扫过来经常掉不进缝里。现在整块只有一个
/// DragTarget，指针落在第 i 张的左半边就插到 i 前面、右半边插到 i 后面，
/// 任意横向位置都能吸住，视觉缝也能压到 4px。
class _TierItemsArea extends StatefulWidget {
  const _TierItemsArea({
    required this.items,
    required this.coverWidth,
    required this.coverHeight,
    required this.gap,
    required this.onAccept,
    required this.onItemTap,
  });

  final List<TierItem> items;
  final double coverWidth;
  final double coverHeight;
  final double gap;
  final void Function(String itemId, int index) onAccept;
  final void Function(TierItem item) onItemTap;

  @override
  State<_TierItemsArea> createState() => _TierItemsAreaState();
}

class _TierItemsAreaState extends State<_TierItemsArea> {
  final GlobalKey _contentKey = GlobalKey();
  int? _insertIndex;

  double get _step => widget.coverWidth + widget.gap;

  /// 指针全局坐标 → 卡片内容坐标系 → 第几个落点。
  int _indexFor(Offset globalOffset) {
    final box = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    final dx = box == null ? 0.0 : box.globalToLocal(globalOffset).dx;
    return (dx / _step).round().clamp(0, widget.items.length);
  }

  void _updateInsertIndex(Offset globalOffset) {
    final index = _indexFor(globalOffset);
    if (_insertIndex != index) setState(() => _insertIndex = index);
  }

  double _lineLeft(int index) {
    final raw = index * _step - widget.gap / 2 - 1.5;
    final max = widget.items.length * _step - widget.gap - 3;
    if (max <= 0) return 0;
    return raw.clamp(0.0, max);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        _updateInsertIndex(details.offset);
        return true;
      },
      onMove: (details) => _updateInsertIndex(details.offset),
      onLeave: (_) {
        if (_insertIndex != null) setState(() => _insertIndex = null);
      },
      onAcceptWithDetails: (details) {
        final index = _insertIndex ?? _indexFor(details.offset);
        setState(() => _insertIndex = null);
        widget.onAccept(details.data, index);
      },
      builder: (context, candidates, rejected) {
        final active = candidates.isNotEmpty;
        return Container(
          alignment: Alignment.centerLeft,
          color: active ? colors.primary.withValues(alpha: 0.06) : null,
          child: widget.items.isEmpty
              ? const SizedBox.expand()
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Row(
                        key: _contentKey,
                        children: [
                          for (final item in widget.items)
                            _ItemDraggable(
                              item: item,
                              width: widget.coverWidth,
                              height: widget.coverHeight,
                              gap: widget.gap,
                              onTap: () => widget.onItemTap(item),
                            ),
                        ],
                      ),
                      if (active && _insertIndex != null)
                        Positioned(
                          left: _lineLeft(_insertIndex!),
                          top: 0,
                          child: Container(
                            width: 3,
                            height: widget.coverHeight,
                            color: colors.primary,
                          ),
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _ItemDraggable extends StatelessWidget {
  const _ItemDraggable({
    required this.item,
    required this.width,
    required this.height,
    required this.onTap,
    this.gap = 0,
  });

  final TierItem item;
  final double width;
  final double height;
  final VoidCallback onTap;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final cover = SizedBox(
      width: width,
      height: height,
      child: WidgetCoverTile(path: item.imagePath, url: item.imageUrl),
    );
    return Padding(
      padding: EdgeInsets.only(right: gap),
      child: Draggable<String>(
        data: item.id,
        // 以指针为锚点：这样 DragTargetDetails.offset 就是指针的全局坐标，
        // 落点可以直接按横坐标算，不用再去猜抓取点偏移。
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Transform.translate(
          offset: Offset(-width / 2, -height / 2),
          child: Material(
            color: Colors.transparent,
            child: Opacity(opacity: 0.92, child: cover),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.25, child: cover),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(onTap: onTap, child: cover),
        ),
      ),
    );
  }
}

class _PoolSection extends StatelessWidget {
  const _PoolSection({
    required this.pool,
    required this.coverWidth,
    required this.coverHeight,
    required this.onAccept,
    required this.onAdd,
    required this.onItemTap,
  });

  final List<TierItem> pool;
  final double coverWidth;
  final double coverHeight;
  final void Function(String itemId, int index) onAccept;
  final VoidCallback onAdd;
  final void Function(TierItem item) onItemTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => onAccept(details.data, pool.length),
      builder: (context, candidates, rejected) {
        final active = candidates.isNotEmpty;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 96,
              child: Padding(
                padding: const EdgeInsets.only(top: 30, left: 8),
                child: Text(
                  '备选',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Container(
                color: active ? colors.primary.withValues(alpha: 0.05) : null,
                padding: const EdgeInsets.only(left: 3),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in pool)
                      _ItemDraggable(
                        item: item,
                        width: coverWidth,
                        height: coverHeight,
                        onTap: () => onItemTap(item),
                      ),
                    InkWell(
                      onTap: onAdd,
                      // 备选区也保持直角，和上面的档位行一致。
                      child: Container(
                        width: coverWidth,
                        height: coverHeight,
                        decoration: BoxDecoration(
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        child: Icon(
                          Icons.add,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 备选加号弹窗：搜索番剧 / 本地图片。
class _AddItemDialog extends StatefulWidget {
  const _AddItemDialog({
    required this.isAdded,
    required this.onPickAnime,
    required this.onPickLocal,
  });

  final bool Function(int bangumiId) isAdded;
  final Future<void> Function(BangumiItem item) onPickAnime;
  final Future<void> Function(String source) onPickLocal;

  @override
  State<_AddItemDialog> createState() => _AddItemDialogState();
}

class _AddItemDialogState extends State<_AddItemDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final TextEditingController _search = TextEditingController();
  List<BangumiItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _lastKeyword = '';
  String _localPath = '';

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String keyword) async {
    final text = keyword.trim();
    if (text.isEmpty) return;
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

  Future<void> _pickAnime(BangumiItem item) async {
    await widget.onPickAnime(item);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pickLocal() async {
    final path = await pickLocalImagePath();
    if (path == null || !mounted) return;
    setState(() => _localPath = path);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 420,
        height: 460,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('加入备选', style: theme.textTheme.titleMedium),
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
              tabs: const [
                Tab(text: '搜索番剧'),
                Tab(text: '本地图片'),
              ],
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
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _search,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: '搜索番剧名',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: _runSearch,
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: LoadingIndicator())
              : !_searched
              ? Center(
                  child: Text(
                    '输入番剧名搜索',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : _results.isEmpty
              ? Center(
                  child: Text(
                    '没有找到「$_lastKeyword」',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _results.length,
                  itemBuilder: (context, index) {
                    final item = _results[index];
                    final added = widget.isAdded(item.id);
                    final name = item.nameCn.trim().isEmpty
                        ? item.name
                        : item.nameCn;
                    return InkWell(
                      onTap: () => _pickAnime(item),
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
                            if (added)
                              Icon(
                                Icons.check,
                                size: 17,
                                color: colors.primary,
                              )
                            else
                              Icon(
                                Icons.add,
                                size: 17,
                                color: colors.onSurfaceVariant,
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        children: [
          Expanded(
            child: InkWell(
              onTap: _pickLocal,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: _localPath.isEmpty
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.image_outlined,
                            size: 28,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '选择图片',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      )
                    : Image.file(
                        File(_localPath),
                        fit: BoxFit.cover,
                        width: double.infinity,
                      ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _localPath.isEmpty
                  ? null
                  : () async {
                      await widget.onPickLocal(_localPath);
                      if (!mounted) return;
                      Navigator.of(context).maybePop();
                    },
              child: const Text('加入备选'),
            ),
          ),
        ],
      ),
    );
  }
}
