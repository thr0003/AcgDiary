import 'package:flutter/material.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/card/bangumi_view_cells.dart';
import 'package:acg_diary/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/logging/logger.dart';
import 'package:acg_diary/utils/device.dart';

/// 年鉴的两种展示形态（会话 CT 加）：封面墙 / 卡片，没有「详细信息」。
enum _YearbookView {
  coverWall('封面墙', Icons.grid_view_rounded),
  card('卡片', Icons.view_module_rounded);

  const _YearbookView(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// 年鉴：给定年 + 季度首月（1 / 4 / 7 / 10），拉 Bangumi 全量新番铺照片墙。
///
/// 数据源是 `getCalendarBySearch`（`filter.air_date` + `type 2`，时间表切季度
/// 用的同一个接口）。拉到的番**不入库、封面也不缓存**：这里是临时浏览，
/// 点进去走 `/info/` 的 Bangumi 详情页，看完就走。
class YearbookPage extends StatefulWidget {
  const YearbookPage({super.key});

  @override
  State<YearbookPage> createState() => _YearbookPageState();
}

class _YearbookPageState extends State<YearbookPage> {
  static const List<int> _months = <int>[1, 4, 7, 10];

  /// 这个搜索接口单页上限就是 20 条（时间表原代码同样按 20 分页），
  /// 传 50 也只回 20 条 —— 之前按 50 分页，第一页就被「不足一页」判成结束了，
  /// 所以每季永远只有 20 部。
  static const int _pageSize = 20;

  /// 20 × 30 = 600 部的余量，一季新番最多一两百部，翻得完。
  static const int _maxPages = 30;

  late int _year;
  late int _month;

  List<BangumiItem> _items = const [];
  bool _loading = true;
  bool _failed = false;
  int _requestId = 0;

  /// 默认保持原来的照片墙；卡片视图切换只在本页存活，不写设置。
  _YearbookView _view = _YearbookView.coverWall;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = ((now.month - 1) ~/ 3) * 3 + 1;
    // initState 里直接 setState 会撞上「build 期间 markNeedsBuild」，放到首帧后。
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// 季度首月 → 接口的 air_date 范围。
  ///
  /// 和时间表一致：起始月往前推一个月（很多番会提前几天首播），
  /// 结尾是下一季首月，右开区间。
  List<String> _dateRange(int year, int month) {
    final start = DateTime(year, month - 1, 1);
    final end = DateTime(year, month + 3, 1);
    return <String>[start.toString(), end.toString()];
  }

  Future<void> _load() async {
    final requestId = ++_requestId;
    setState(() {
      _loading = true;
      _failed = false;
      _items = const [];
    });
    final range = _dateRange(_year, _month);
    final collected = <BangumiItem>[];
    final seenIds = <int>{};
    var failed = false;

    for (var page = 0; page < _maxPages; page++) {
      final buckets = await BangumiApi.getCalendarBySearch(
        range,
        _pageSize,
        page * _pageSize,
      );
      if (requestId != _requestId) return;
      final flat = <BangumiItem>[for (final day in buckets) ...day];
      var added = 0;
      for (final item in flat) {
        if (seenIds.add(item.id)) {
          collected.add(item);
          added++;
        }
      }
      if (flat.isEmpty) {
        if (page == 0) failed = true;
        break;
      }
      if (mounted && requestId == _requestId) {
        setState(() => _items = List<BangumiItem>.of(collected));
      }
      // 只用「整页没有一条新番」判结束：airWeekday=0 的条目会在分桶时被丢掉，
      // 拿 flatten 后的长度跟 _pageSize 比会误判为最后一页。
      if (added == 0) break;
    }

    if (requestId != _requestId || !mounted) return;
    if (failed) KazumiLogger().w('Yearbook: 拉取 ${_year}年$_month月 新番失败');
    setState(() {
      _items = List<BangumiItem>.of(collected);
      _loading = false;
      _failed = failed;
    });
  }

  void _changeYear(int delta) {
    final year = _year + delta;
    if (year < 1970 || year > DateTime.now().year + 1) return;
    setState(() => _year = year);
    _load();
  }

  /// 点年份数字下拉选年（箭头还能一年年点，两个入口共存）。
  void _selectYear(int year) {
    if (year == _year) return;
    setState(() => _year = year);
    _load();
  }

  /// 年份下拉：年代 tab + 该年代 10 个年份的紧凑网格（单选，当前年份打勾）。
  ///
  /// 旧版是 1970 到今年+1 一路倒排的长菜单，一屏铺不下、把照片墙全挡住；
  /// 现在先切年代再看年份，面板固定一屏放得下。左右箭头仍可逐年点。
  Widget _buildYearPicker(ThemeData theme) {
    final colors = theme.colorScheme;
    return PopupMenuButton<int>(
      tooltip: '选择年份',
      // 不传 initialValue：一旦和 item 的 value 相同，PopupMenuItem 会给自己涂一块
      // 直角高亮（面板的圆角盖不住），就是那个很丑的矩形。选中态由面板自己画。
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      // 弹窗的底色 / 圆角 / 阴影交给菜单自己画：面板自己画阴影会被菜单裁掉。
      elevation: 8,
      shadowColor: colors.shadow.withValues(alpha: 0.4),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      constraints: const BoxConstraints.tightFor(width: 360),
      onSelected: (_) {},
      itemBuilder: (context) => [
        PopupMenuItem<int>(
          // 哨兵值，永远不会等于任何年份，避免菜单再认成「当前项」。
          value: -1,
          height: 168,
          padding: EdgeInsets.zero,
          child: _YearGridPanel(
            currentYear: _year,
            minYear: 1970,
            maxYear: DateTime.now().year + 1,
            onPick: (year) {
              Navigator.of(context).pop();
              _selectYear(year);
            },
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$_year',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.arrow_drop_down,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  void _selectMonth(int month) {
    if (_month == month) return;
    setState(() => _month = month);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 72,
        title: Text(
          '年鉴',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [Padding(
          padding: const EdgeInsets.only(right: 12),
          child: _buildViewButton(theme),
        )],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = (constraints.maxWidth - 32).clamp(0.0, 1280.0);
            final inset = (constraints.maxWidth - contentWidth) / 2;
            return Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, 4, inset, 0),
                  child: _buildHeader(theme),
                ),
                Expanded(child: _buildBody(inset, contentWidth)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final colors = theme.colorScheme;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: '上一年',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : () => _changeYear(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            _buildYearPicker(theme),
            IconButton(
              tooltip: '下一年',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : () => _changeYear(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final month in _months) ...[
              _MonthChip(
                label: '$month 月',
                selected: _month == month,
                onTap: () => _selectMonth(month),
              ),
              if (month != _months.last) const SizedBox(width: 8),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 10),
          child: Row(
            children: [
              Text(
                '共 ${_items.length} 部',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
              if (_loading)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 右上角视图切换：与时间表那个选项按钮同一位置、同一套胶囊样式，
  /// 区别只在于这里只有两项，点开直接是个小菜单，不再单开面板。
  Widget _buildViewButton(ThemeData theme) {
    final colors = theme.colorScheme;
    return PopupMenuButton<_YearbookView>(
      tooltip: '切换视图：${_view.label}',
      position: PopupMenuPosition.under,
      // 不传 initialValue：一旦和某个 item 的 value 相同，PopupMenuItem 会给自己
      // 涂一块直角高亮（面板圆角盖不住的那个矩形）。当前项由行尾的对勾表示。
      // 底色 / 圆角 / 阴影与年份菜单保持同一套，别一个圆一个方。
      elevation: 8,
      shadowColor: colors.shadow.withValues(alpha: 0.4),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      borderRadius: BorderRadius.circular(16),
      // 让菜单按圆角裁剪：item 的 hover / 按下高亮是矩形，不裁会顶出圆角。
      clipBehavior: Clip.antiAlias,
      onSelected: (view) {
        if (view == _view) return;
        setState(() => _view = view);
      },
      itemBuilder: (context) => [
        for (final view in _YearbookView.values)
          PopupMenuItem(
            value: view,
            child: Row(
              children: [
                Icon(
                  view.icon,
                  size: 18,
                  color: view == _view ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Text(view.label),
                if (view == _view) ...[
                  const Spacer(),
                  Icon(Icons.check, size: 18, color: colors.primary),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_view.icon, size: 18, color: colors.onSecondaryContainer),
            const SizedBox(width: 6),
            Text(
              _view.label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onSecondaryContainer,
              ),
            ),
            Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: colors.onSecondaryContainer,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(double inset, double contentWidth) {
    if (_failed) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: BangumiMirrorErrorWidget(onRetry: _load),
      );
    }
    if (_items.isEmpty) {
      if (_loading) return const Center(child: LoadingIndicator());
      return GeneralEmptyState(
        icon: Icons.photo_album_outlined,
        title: '这一季还没有可展示的番剧',
        actions: [
          FilledButton.tonal(
            onPressed: _load,
            child: const Text('重试'),
          ),
        ],
      );
    }

    return switch (_view) {
      _YearbookView.coverWall => _buildCoverWall(inset, contentWidth),
      _YearbookView.card => _buildCards(inset, contentWidth),
    };
  }

  /// 封面墙：与数据库封面墙同一套网格参数（列宽按 168 切、封面 158 : 245）。
  Widget _buildCoverWall(double inset, double contentWidth) {
    final layout = BangumiCoverLayout.of(
      contentWidth + inset * 2,
      horizontalInset: inset,
    );
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: layout.columns,
        mainAxisSpacing: BangumiCoverLayout.mainSpacing,
        crossAxisSpacing: BangumiCoverLayout.crossSpacing,
        mainAxisExtent: layout.cellExtent,
      ),
      itemCount: _items.length,
      itemBuilder: (context, index) {
        final item = _items[index];
        return BangumiCoverCell(
          item: item,
          coverHeight: layout.coverHeight,
          onTap: () => openBangumiInfo(context, item),
        );
      },
    );
  }

  /// 卡片：与数据库「卡片」视图同款 2:1 卡片（左封面 + 右标题）。
  Widget _buildCards(double inset, double contentWidth) {
    final layout = BangumiCardLayout.of(
      contentWidth,
      phonePortrait:
          !isDesktop() &&
          MediaQuery.orientationOf(context) == Orientation.portrait,
    );
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: layout.columns,
        mainAxisSpacing: BangumiCardLayout.gap,
        crossAxisSpacing: BangumiCardLayout.gap,
        mainAxisExtent: layout.cardHeight,
      ),
      itemCount: _items.length,
      itemBuilder: (context, index) {
        final item = _items[index];
        return BangumiCardTile(
          item: item,
          onTap: () => openBangumiInfo(context, item),
        );
      },
    );
  }
}

/// 年份选择面板：上排年代 tab（2020s…1970s），下排该年代的年份网格。
///
/// 自己持有当前 tab，切换 tab 不会关掉弹窗；点年份回调 [onPick] 由外层关闭
/// 弹窗并切换年份。只高亮当前年份一个，不做多选。
class _YearGridPanel extends StatefulWidget {
  const _YearGridPanel({
    required this.currentYear,
    required this.minYear,
    required this.maxYear,
    required this.onPick,
  });

  final int currentYear;
  final int minYear;
  final int maxYear;
  final ValueChanged<int> onPick;

  @override
  State<_YearGridPanel> createState() => _YearGridPanelState();
}

class _YearGridPanelState extends State<_YearGridPanel> {
  late int _decade;

  @override
  void initState() {
    super.initState();
    _decade = widget.currentYear ~/ 10 * 10;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final decades = <int>[];
    for (var d = widget.maxYear ~/ 10 * 10; d >= widget.minYear; d -= 10) {
      decades.add(d);
    }
    final firstYear = _decade < widget.minYear ? widget.minYear : _decade;
    final lastYear = _decade + 9 > widget.maxYear ? widget.maxYear : _decade + 9;
    final years = <int>[];
    for (var y = lastYear; y >= firstYear; y--) {
      years.add(y);
    }

    // 底色 / 圆角 / 阴影由外层菜单（PopupMenuButton 的 shape + elevation）承担，
    // 这里只管排版，避免自己画的阴影被菜单的裁剪切掉。
    // 不透明底色：PopupMenuItem 自己 hover / pressed 时会在整块 item 上画一层直角
    // 高亮，这层底色把它盖住，只剩面板内部的圆角元素。
    return Container(
      color: colors.surfaceContainerHigh,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '选择年份',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                ),
              ),
              const Spacer(),
              // 顺带告诉用户这个年代实际覆盖到哪几年（最新年代只到明年）。
              Text(
                '$firstYear – $lastYear',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.75),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildDecadeBar(colors, decades),
          const SizedBox(height: 14),
          // 固定 38 高的格子（原来按比例算，宽度一变高度就飘）。
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              mainAxisExtent: 38,
            ),
            itemCount: years.length,
            itemBuilder: (context, index) => _YearCell(
              year: years[index],
              selected: years[index] == widget.currentYear,
              onTap: () => widget.onPick(years[index]),
            ),
          ),
        ],
      ),
    );
  }

  /// 年代条：6 段以内平分整行；再往后（2030 年时 maxYear=2031，会变成 7 段）平分
  /// 会把「2030s」这类标签挤成蚂蚁字，改成固定段宽 + 横向滚动，面板宽度不跟着涨
  /// （手机屏宽有限，动态加宽会顶出屏幕）。
  Widget _buildDecadeBar(ColorScheme colors, List<int> decades) {
    final chips = <Widget>[
      for (final decade in decades)
        _YearDecadeChip(
          label: '${decade}s',
          selected: decade == _decade,
          onTap: () {
            if (decade != _decade) setState(() => _decade = decade);
          },
        ),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: decades.length <= 6
          ? Row(
              children: [
                for (final chip in chips) Expanded(child: chip),
              ],
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final chip in chips) SizedBox(width: 54, child: chip),
                ],
              ),
            ),
    );
  }
}

class _YearDecadeChip extends StatelessWidget {
  const _YearDecadeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        height: 28,
        decoration: BoxDecoration(
          color: selected ? colors.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: colors.shadow.withValues(alpha: 0.12),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: Center(
              // 极窄窗口下 6 段平分可能挤，缩字而不是撑破。
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    label,
                    maxLines: 1,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
                      fontWeight: selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _YearCell extends StatelessWidget {
  const _YearCell({
    required this.year,
    required this.selected,
    required this.onTap,
  });

  final int year;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: selected ? colors.primaryContainer : Colors.transparent,
          border: selected
              ? null
              : Border.all(color: colors.outlineVariant.withValues(alpha: 0.45)),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: Text(
                '$year',
                maxLines: 1,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: selected
                      ? colors.onPrimaryContainer
                      : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthChip extends StatelessWidget {
  const _MonthChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.secondaryContainer : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected
                ? colors.onSecondaryContainer
                : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}

