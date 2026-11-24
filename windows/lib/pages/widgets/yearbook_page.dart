import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/card/network_img_layer.dart';
import 'package:acg_diary/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/logging/logger.dart';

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
  static const int _pageSize = 50;
  static const int _maxPages = 8;

  late int _year;
  late int _month;

  List<BangumiItem> _items = const [];
  bool _loading = true;
  bool _failed = false;
  int _requestId = 0;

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
      if (added == 0 || flat.length < _pageSize) break;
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
      initialValue: _year,
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      elevation: 0,
      color: Colors.transparent,
      constraints: const BoxConstraints.tightFor(width: 360),
      onSelected: (_) {},
      itemBuilder: (context) => [
        PopupMenuItem<int>(
          value: _year,
          height: 150,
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

    // 与数据库封面墙完全同一套网格参数：列宽按 168 切、列间距 12、行间距 14，
    // 封面 158 : 245 等比缩放，标题两行 + 上下留白共 47。
    // 注意 contentWidth 已扣掉左右各 16 的内边距，算列数要补回 32，
    // 这样列数与格子宽度才能和数据库逐像素一致。
    const crossSpacing = 12.0;
    final columns = ((contentWidth + 32) / 168).floor().clamp(2, 8);
    final cellWidth = (contentWidth - crossSpacing * (columns - 1)) / columns;
    final coverHeight = cellWidth * 245 / 158;
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 14,
        crossAxisSpacing: crossSpacing,
        mainAxisExtent: coverHeight + 47,
      ),
      itemCount: _items.length,
      itemBuilder: (context, index) {
        final item = _items[index];
        return _YearbookCell(item: item, coverHeight: coverHeight);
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
    final colors = Theme.of(context).colorScheme;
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

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final decade in decades)
                _YearDecadeChip(
                  label: '${decade}s',
                  selected: decade == _decade,
                  onTap: () {
                    if (decade != _decade) setState(() => _decade = decade);
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 5,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: 65 / 34,
            children: [
              for (final year in years)
                _YearCell(
                  year: year,
                  selected: year == widget.currentYear,
                  onTap: () => widget.onPick(year),
                ),
            ],
          ),
        ],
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
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? colors.secondaryContainer : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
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
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.secondaryContainer : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          selected ? '✓ $year' : '$year',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: selected ? colors.onSecondaryContainer : colors.onSurface,
            fontWeight: selected ? FontWeight.w600 : null,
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

class _YearbookCell extends StatelessWidget {
  const _YearbookCell({required this.item, required this.coverHeight});

  final BangumiItem item;
  final double coverHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final url = item.images['large'] ?? item.images['common'] ?? '';
    final title = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => context.pushNamed('/info/', arguments: item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: coverHeight,
              width: double.infinity,
              child: url.trim().isEmpty
                  ? ColoredBox(
                      color: colors.surfaceContainerHigh,
                      child: Icon(
                        Icons.image_not_supported_outlined,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : NetworkImgLayer(
                      src: url,
                      width: coverHeight * 3 / 4,
                      height: coverHeight,
                      fit: BoxFit.cover,
                      borderRadius: BorderRadius.zero,
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
