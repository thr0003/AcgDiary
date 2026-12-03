import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_plan.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/pages/plan/plan_search_dialog.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/utils/device.dart';
import 'package:acg_diary/utils/kf_date.dart';

enum _PlanRowAction { detail, sort, delete }

class PlanDetailPage extends StatefulWidget {
  const PlanDetailPage({super.key, required this.planId});

  final String planId;

  @override
  State<PlanDetailPage> createState() => _PlanDetailPageState();
}

class _PlanDetailPageState extends State<PlanDetailPage> {
  AnimePlan? _plan;
  List<String> _order = const [];
  List<String> _orderBeforeSort = const [];
  bool _sorting = false;

  /// 显示哪些列（`cover` / `air` / `tags`）。番剧名固定显示，不在此列。
  late final Set<String> _columns = _initialColumns();

  /// 是否把当前顺序整体倒过来（只在展示层生效）。
  bool _reversed = GStorage.getSetting(AppSettings.planReversed);

  /// 没存过设置时按平台取默认：桌面三列全显，手机先不显示标签列。
  static Set<String> _initialColumns() {
    final raw = GStorage.getSetting(AppSettings.planColumns);
    if (raw.isEmpty) {
      return isDesktop()
          ? {'cover', 'air', 'tags'}
          : {'cover', 'air'};
    }
    return raw.split(',').where((item) => item.isNotEmpty).toSet();
  }

  bool get _showCover => _columns.contains('cover');
  bool get _showAir => _columns.contains('air');
  bool get _showTags => _columns.contains('tags');

  void _toggleColumn(String key, bool on) {
    setState(() {
      if (on) {
        _columns.add(key);
      } else {
        _columns.remove(key);
      }
    });
    GStorage.putSetting(AppSettings.planColumns, _columns.join(','));
  }

  void _toggleReverse() {
    setState(() => _reversed = !_reversed);
    GStorage.putSetting(AppSettings.planReversed, _reversed);
  }

  @override
  void initState() {
    super.initState();
    _plan = LibraryStore.instance.planById(widget.planId);
    _order = List<String>.of(_plan?.entryKeys ?? const []);
    LibraryStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {
      _plan = LibraryStore.instance.planById(widget.planId);
      if (!_sorting) {
        _order = List<String>.of(_plan?.entryKeys ?? const []);
      }
    });
  }

  void _openDetail(AnimeEntry entry) {
    context.pushNamed(
      '/animeDetail/',
      arguments: AnimeDetailArgs(key: entry.key),
    );
  }

  Future<void> _remove(AnimeEntry entry) async {
    await LibraryStore.instance.removeAnimeFromPlan(widget.planId, entry.key);
    if (!mounted) return;
    KazumiDialog.showToast(message: '已从计划移除');
  }

  void _startSort() {
    setState(() {
      _sorting = true;
      _orderBeforeSort = List<String>.of(_order);
    });
  }

  Future<void> _finishSort() async {
    await LibraryStore.instance.reorderPlanEntries(widget.planId, _order);
    if (!mounted) return;
    setState(() => _sorting = false);
  }

  void _cancelSort() {
    setState(() {
      _order = List<String>.of(_orderBeforeSort);
      _sorting = false;
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    if (!_sorting) return;
    setState(() {
      final item = _order.removeAt(oldIndex);
      _order.insert(newIndex, item);
    });
  }

  Future<void> _addAnime() async {
    // 倒序时把新条目插到数据最前，视图反转后它仍显示在最下方。
    await showPlanSearchDialog(
      context,
      widget.planId,
      prepend: _reversed && !_sorting,
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    if (plan == null) {
      return Scaffold(
        appBar: const SysAppBar(title: Text('计划表')),
        body: const Center(child: Text('这个计划已经不在了')),
      );
    }
    // 倒序只在展示层做：排序模式（拖拽）里必须用真实顺序，否则拖完对不上。
    final keys = _reversed && !_sorting ? _order.reversed : _order;
    final entries = [
      for (final key in keys) LibraryStore.instance.animeByKey(key),
    ].whereType<AnimeEntry>().toList();
    return PopScope(
      canPop: !_sorting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _sorting) _cancelSort();
      },
      child: Scaffold(
        appBar: SysAppBar(
          title: Text(plan.name, overflow: TextOverflow.ellipsis),
          actions: _sorting
              ? [
                  FilledButton(
                    onPressed: _finishSort,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                    ),
                    child: const Text('完成'),
                  ),
                  TextButton(
                    onPressed: _cancelSort,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.only(left: 10, right: 4),
                    ),
                    child: const Text('取消'),
                  ),
                ]
              : [
                  // 升降序：把当前顺序整体倒过来，不写回计划里存的顺序。
                  // 默认（正序）箭头朝下，倒序时朝上。
                  IconButton(
                    tooltip: _reversed ? '当前倒序，点击改成正序' : '当前正序，点击改成倒序',
                    onPressed: _toggleReverse,
                    icon: Icon(
                      _reversed
                          ? Icons.arrow_upward_rounded
                          : Icons.arrow_downward_rounded,
                    ),
                  ),
                  // 「显示哪些列」已经搬到表头右上角的 ⋮（与数据库详细信息表
                  // 一致），AppBar 这里不再放第二个入口。
                ],
        ),
        floatingActionButton: _sorting
            ? null
            : FloatingActionButton(
                onPressed: _addAnime,
                tooltip: '添加番剧',
                shape: const CircleBorder(),
                child: const Icon(Icons.add),
              ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              _PlanTableHeader(
                sorting: _sorting,
                showCover: _showCover,
                showAir: _showAir,
                showTags: _showTags,
                columns: _columns,
                onToggleColumn: (key) =>
                    _toggleColumn(key, !_columns.contains(key)),
                onToggleCover: () => _toggleColumn('cover', !_showCover),
              ),
              Divider(
                height: 1,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              Expanded(
                child: entries.isEmpty
                    ? const GeneralEmptyState(
                        icon: Icons.video_library_outlined,
                        title: '计划里还没有番剧',
                      )
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: entries.length,
                        onReorderItem: _onReorder,
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          return _PlanRow(
                            key: ValueKey(entry.key),
                            entry: entry,
                            index: index,
                            sorting: _sorting,
                            showCover: _showCover,
                            showAir: _showAir,
                            showTags: _showTags,
                            onTap: () => _openDetail(entry),
                            onAction: (action) {
                              switch (action) {
                                case _PlanRowAction.detail:
                                  _openDetail(entry);
                                case _PlanRowAction.sort:
                                  _startSort();
                                case _PlanRowAction.delete:
                                  _remove(entry);
                              }
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 计划表的列间距与最小宽度。空间不够时只压缩标题（底线 56：「标题」两字
/// 加眼睛按钮），标签列最后让位；放送列锁在 70，「2006年10月」不会被折成
/// 两行。空间富余时（桌面宽屏）按 4:2:3 的比例一起放大，排布才均匀。
const double _planColGap = 10;
const double _planAirMinWidth = 70;
const double _planTagMinWidth = 80;
const double _planTagFloorWidth = 40;
const double _planTitleMinWidth = 56;

/// 行首固定占位：封面 44 + 右侧 12（封面尺寸与数据库详细信息表一致）。
const double _planCoverSpan = 56;

/// 表头右上角「列开关」按钮的点击区。悬浮在行末那 40 宽的占位里，
/// 不参与 Row 布局，所以不占任何列宽。
const double _planMenuSlot = 24;

/// 算好的列宽。表头标题列比数据行宽出封面那 [_planCoverSpan]：表头左边没有
/// 封面，「标题 + 眼睛」又要永远贴行首，多出来的宽度就落在列内右侧的空白上，
/// 这样后面的「放送 / 标签」起点才能和数据行对齐，切换图片列时也不跳动。
class _PlanColumns {
  const _PlanColumns({required this.title, required this.air, required this.tag});

  final double title;
  final double air;
  final double tag;

  static _PlanColumns of(
    double maxWidth, {
    required bool showCover,
    required bool showAir,
    required bool showTags,
    required bool sorting,
  }) {
    // 左 16 / 右 10：右边只留一点，行末那个 ⋮ 才能贴得靠右。
    const pad = 26.0;
    const drag = 34.0; // 排序模式的拖拽把手
    const more = 40.0; // 行尾「更多」
    final fixed =
        pad + (showCover ? _planCoverSpan : 0) + (sorting ? drag : 0) + more;
    // 标题后、放送后、标签后各一个间距。
    final gaps = 1 + (showAir ? 1 : 0) + (showTags ? 1 : 0);
    final flex = 4 + (showAir ? 2 : 0) + (showTags ? 3 : 0);
    final inner = maxWidth - fixed - _planColGap * gaps;
    final unit = inner > 0 ? inner / flex : 0.0;
    var air = showAir ? math.max(unit * 2, _planAirMinWidth) : 0.0;
    var tag = showTags ? math.max(unit * 3, _planTagMinWidth) : 0.0;
    var title = inner - air - tag;
    if (title < _planTitleMinWidth) {
      // 窄屏极值：标题先保底，标签让位到 40，实在不够才动放送。
      var need = _planTitleMinWidth - title;
      final cut = math.min(need, math.max(0.0, tag - _planTagFloorWidth));
      tag -= cut;
      need -= cut;
      if (need > 0) air = math.max(0.0, air - need);
      title = inner - air - tag;
    }
    return _PlanColumns(
      title: math.max(0.0, title),
      air: air,
      tag: tag,
    );
  }
}

class _PlanTableHeader extends StatelessWidget {
  const _PlanTableHeader({
    required this.sorting,
    required this.showCover,
    required this.showAir,
    required this.showTags,
    required this.columns,
    required this.onToggleColumn,
    required this.onToggleCover,
  });

  final bool sorting;
  final bool showCover;
  final bool showAir;
  final bool showTags;

  /// 当前显示的列 key（`cover` / `air` / `tags`），用来画菜单里的勾选框。
  final Set<String> columns;
  final ValueChanged<String> onToggleColumn;
  final VoidCallback onToggleCover;

  /// 列显隐菜单里的一项：勾上即显示，点一次菜单不关，可以连着勾几列。
  Widget _columnMenuItem(String key, String label) {
    final on = columns.contains(key);
    return MenuItemButton(
      closeOnActivate: false,
      onPressed: () => onToggleColumn(key),
      leadingIcon: Icon(
        on ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
        size: 20,
      ),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // 表头在滚动区外（见 build），往下滑时这一行一直置于顶部。
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _PlanColumns.of(
          constraints.maxWidth,
          showCover: showCover,
          showAir: showAir,
          showTags: showTags,
          sorting: sorting,
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 10, 4),
          // 高度固定 40（同数据库详细信息表的表头）：切换图片列时不跳动。
          child: SizedBox(
            height: 40,
            child: Stack(
              children: [
                // 文字占满整行；列开关按钮叠在右上角，不参与 Row 布局，
                // 所以不会从「标题 / 放送 / 标签」那里抢走任何宽度。
                Positioned.fill(
                  child: Row(
                    children: [
                      // 序号列已经去掉；排序模式下这里只留拖拽把手的宽度。
                      if (sorting) const SizedBox(width: 34),
                      SizedBox(
                        width: cols.title + (showCover ? _planCoverSpan : 0),
                        child: Row(
                          children: [
                            Text('标题', style: style),
                            const SizedBox(width: 6),
                            IconButton(
                              tooltip: showCover ? '隐藏图片列' : '显示图片列',
                              iconSize: 16,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 24,
                                height: 24,
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: onToggleCover,
                              icon: Icon(
                                showCover
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 16,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: _planColGap),
                      if (showAir) ...[
                        SizedBox(
                          width: cols.air,
                          child: Text('放送', style: style),
                        ),
                        const SizedBox(width: _planColGap),
                      ],
                      if (showTags) ...[
                        SizedBox(
                          width: cols.tag,
                          child: Text('标签', style: style),
                        ),
                        const SizedBox(width: _planColGap),
                      ],
                      // 行末「更多」的占位：数据行那里有个 40 宽的 ⋮，
                      // 这份占位让各列和数据行左边缘对齐。
                      const SizedBox(width: 40),
                    ],
                  ),
                ),
                // 右上角的列开关：点开勾选要显示哪几列，勾一下菜单不关。
                // 悬浮在行末那个 40 宽的占位里，碰不到任何列标题文字。
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: KazumiMoreButton(
                      tooltip: '显示哪些列',
                      size: _planMenuSlot,
                      iconSize: 16,
                      menuChildren: [
                        _columnMenuItem('cover', '图片'),
                        _columnMenuItem('air', '放送'),
                        _columnMenuItem('tags', '标签'),
                      ],
                    ),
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

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    super.key,
    required this.entry,
    required this.index,
    required this.sorting,
    required this.showCover,
    required this.showAir,
    required this.showTags,
    required this.onTap,
    required this.onAction,
  });

  final AnimeEntry entry;
  final int index;
  final bool sorting;
  final bool showCover;
  final bool showAir;
  final bool showTags;
  final VoidCallback onTap;
  final ValueChanged<_PlanRowAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final watched = entry.status == AnimeStatus.watched;
    // 有封面时行高靠 60 高的封面撑着，上下留 8；封面关掉后没有那 60 撑，
    // 留 10 让两行标题不贴边（与数据库详细信息表的行一致）。
    final pad = showCover ? 8.0 : 10.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _PlanColumns.of(
          constraints.maxWidth,
          showCover: showCover,
          showAir: showAir,
          showTags: showTags,
          sorting: sorting,
        );
        return Material(
          color: sorting
              ? colors.surfaceContainerLow.withValues(alpha: 0.5)
              : watched
              ? colors.surfaceContainerHighest.withValues(alpha: 0.45)
              : Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Opacity(
              opacity: watched ? 0.55 : 1,
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, pad, 10, pad),
                child: Row(
                  children: [
                    // 序号已去掉，排序模式下只留拖拽把手。
                    if (sorting)
                      SizedBox(
                        width: 34,
                        child: ReorderableDragStartListener(
                          index: index,
                          child: Icon(
                            Icons.drag_indicator_rounded,
                            size: 18,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (showCover) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          width: 44,
                          height: 60,
                          child: EntryCover(
                            url: entry.coverSource,
                            placeholderColor: colors.surfaceContainerHighest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    SizedBox(
                      width: cols.title,
                      child: Text(
                        entry.displayTitle,
                        // 有封面时行高由 60 高的封面撑着，最多三行；封面关掉
                        // 后没有那 60 撑，收到两行，免得一行占太高。
                        maxLines: showCover ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: _planColGap),
                    if (showAir) ...[
                      SizedBox(
                        width: cols.air,
                        child: Text(
                          quarterLabelFromAirDate(entry.airDate),
                          // 宽度已经锁死，不让它折成两行把行高顶起来。
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: _planColGap),
                    ],
                    if (showTags) ...[
                      SizedBox(
                        width: cols.tag,
                        child: _TagCell(tags: entry.personalTags),
                      ),
                      const SizedBox(width: _planColGap),
                    ],
                    if (sorting)
                      // 行末「更多」的槽位固定 40：表头靠它对齐，别随按钮缩。
                      const SizedBox(width: 40)
                    else
                      SizedBox(
                        width: 40,
                        // 槽位仍占 40（保证列对齐），按钮缩成 24 并**靠右贴**，
                        // 图标才真正往右挪一截，和表头那个 ⋮ 落在同一竖线上。
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: KazumiMoreButton(
                            size: _planMenuSlot,
                            iconSize: 16,
                            menuChildren: [
                              KazumiMenuItem(
                                label: '详情页',
                                onPressed: () =>
                                    onAction(_PlanRowAction.detail),
                              ),
                              KazumiMenuItem(
                                label: '排序',
                                onPressed: () => onAction(_PlanRowAction.sort),
                              ),
                              const KazumiMenuDivider(),
                              KazumiMenuItem(
                                label: '删除',
                                destructive: true,
                                onPressed: () =>
                                    onAction(_PlanRowAction.delete),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TagCell extends StatelessWidget {
  const _TagCell({required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (tags.isEmpty) {
      // 表头是「标签」两个字，破折号只有一字宽，往右让半个字宽才落在
      // 标题文字的中心下方（同详细信息表的规则）。
      return Padding(
        padding: const EdgeInsets.only(left: 5.5),
        child: Text(
          '—',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }
    final shown = tags.take(2).toList();
    final rest = tags.length - shown.length;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tag in shown)
          Flexible(
            child: Container(
              margin: const EdgeInsets.only(right: 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
          ),
        if (rest > 0)
          Text(
            '+$rest',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colors.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
