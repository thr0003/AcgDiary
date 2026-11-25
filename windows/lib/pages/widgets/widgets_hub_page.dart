import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';

/// 小组件聚合页：五张卡片分别进入时间表 / 年鉴 / 定时提醒 / 从夯到拉 / 最佳盘点。
class WidgetsHubPage extends StatelessWidget {
  const WidgetsHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 72,
        title: Text(
          '小组件',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = (constraints.maxWidth - 32).clamp(0.0, 720.0);
            final inset = (constraints.maxWidth - contentWidth) / 2;
            final columns = contentWidth < 380 ? 1 : 2;
            const gap = 12.0;
            return ListView(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
              children: [
                Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final entry in _entries)
                      SizedBox(
                        width:
                            (contentWidth - gap * (columns - 1)) / columns,
                        child: _WidgetEntryCard(
                          entry: entry,
                          onTap: () => context.pushNamed(entry.route),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _WidgetEntry {
  const _WidgetEntry({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.route,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final String route;
}

const List<_WidgetEntry> _entries = <_WidgetEntry>[
  _WidgetEntry(
    title: '时间表',
    subtitle: '季度新番 · 按星期分组',
    icon: Icons.timeline_outlined,
    accent: Color(0xFF378ADD),
    route: '/tab/widgets/timeline',
  ),
  _WidgetEntry(
    title: '年鉴',
    subtitle: '按年 / 季度浏览新番照片墙',
    icon: Icons.photo_album_outlined,
    accent: Color(0xFFEF9F27),
    route: '/tab/widgets/yearbook',
  ),
  _WidgetEntry(
    title: '定时提醒',
    subtitle: '固定时点弹桌面通知',
    icon: Icons.alarm_outlined,
    accent: Color(0xFF1D9E75),
    route: '/tab/widgets/reminders',
  ),
  _WidgetEntry(
    title: '从夯到拉',
    subtitle: '分级榜单 · 拖拽归类',
    icon: Icons.view_stream_outlined,
    accent: Color(0xFFE24B4A),
    route: '/tab/widgets/tier',
  ),
  _WidgetEntry(
    title: '最佳盘点',
    subtitle: '奖项卡片网格 · 导出海报',
    icon: Icons.grid_view_rounded,
    accent: Color(0xFF7F77DD),
    route: '/tab/widgets/awards',
  ),
];

class _WidgetEntryCard extends StatelessWidget {
  const _WidgetEntryCard({required this.entry, required this.onTap});

  final _WidgetEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: entry.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(entry.icon, size: 20, color: entry.accent),
              ),
              const SizedBox(height: 14),
              Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                entry.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
