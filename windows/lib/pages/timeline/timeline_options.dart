part of 'timeline_page.dart';

const _timelineOptionsTitle = '排序与筛选';

/// 时间表的两种展示形态（会话 CT 加）：封面墙 / 卡片，没有「详细信息」。
enum TimelineView {
  coverWall('封面墙', Icons.grid_view_rounded),
  card('卡片', Icons.view_module_rounded);

  const TimelineView(this.label, this.icon);

  final String label;
  final IconData icon;
}

extension _TimelineSortLabel on TimelineSort {
  String get label => switch (this) {
    TimelineSort.popularity => '热度优先',
    TimelineSort.rating => '评分优先',
    TimelineSort.defaultOrder => '默认顺序',
  };
}

class _TimelineOptionsButton extends StatelessWidget {
  const _TimelineOptionsButton({
    required this.availableWidth,
    required this.sort,
    required this.filterCount,
    required this.onPressed,
  });

  final double availableWidth;
  final TimelineSort sort;
  final int filterCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final compact =
        availableWidth < scaler.scale(16) * 22 || scaler.scale(14) > 28;
    final style = StateActionButton.styleOf(
      context,
    ).copyWith(minimumSize: const WidgetStatePropertyAll(Size(48, 48)));
    final summary =
        '${sort.label}，'
        '${filterCount > 0 ? '已启用 $filterCount 项筛选' : '未启用筛选'}';
    final icon = Badge(
      isLabelVisible: filterCount > 0,
      label: Text('$filterCount'),
      child: const Icon(Icons.tune_rounded, size: 20),
    );
    return Semantics(
      label: _timelineOptionsTitle,
      value: summary,
      button: true,
      onTap: onPressed,
      excludeSemantics: true,
      child: Tooltip(
        message: '$_timelineOptionsTitle：$summary',
        child: compact
            ? FilledButton.tonal(
                style: style,
                onPressed: onPressed,
                child: icon,
              )
            : FilledButton.tonalIcon(
                style: style,
                onPressed: onPressed,
                icon: icon,
                label: Text(sort.label, maxLines: 1),
              ),
      ),
    );
  }
}

class _TimelineOptionsSheet extends StatefulWidget {
  const _TimelineOptionsSheet({
    required this.controller,
    required this.view,
    required this.onViewChanged,
  });

  final TimelineController controller;
  final TimelineView view;
  final ValueChanged<TimelineView> onViewChanged;

  @override
  State<_TimelineOptionsSheet> createState() => _TimelineOptionsSheetState();
}

class _TimelineOptionsSheetState extends State<_TimelineOptionsSheet> {
  late TimelineView _view = widget.view;

  void _pickView(TimelineView view) {
    if (_view == view) return;
    setState(() => _view = view);
    widget.onViewChanged(view);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Observer(
      builder: (context) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MaterialBottomSheetHeader(
              title: _timelineOptionsTitle,
              onClose: () => Navigator.of(context).pop(),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: materialBottomSheetContentPadding,
                children: [
                  ContentSection(
                    title: '视图',
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in TimelineView.values)
                          ChoiceChip(
                            avatar: Icon(option.icon, size: 18),
                            label: Text(option.label),
                            selected: _view == option,
                            onSelected: (_) => _pickView(option),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  ContentSection(
                    title: '排序',
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in TimelineSort.values)
                          ChoiceChip(
                            label: Text(option.label),
                            selected: controller.sort == option,
                            onSelected: (_) => controller.changeSort(option),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  ContentSection.group(
                    title: '显示范围',
                    children: [
                      for (final (title, value, onChanged) in [
                        (
                          '隐藏看过的番剧',
                          controller.notShowWatchedBangumis,
                          controller.setNotShowWatchedBangumis,
                        ),
                        (
                          '只看正在追的番剧',
                          controller.onlyShowWatchingBangumis,
                          controller.setOnlyShowWatchingBangumis,
                        ),
                      ])
                        Builder(
                          builder: (context) => SwitchListTile(
                            statesController: SplitListRow.statesOf(context),
                            title: Text(title),
                            value: value,
                            onChanged: onChanged,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
