import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/bean/widget/tonal_card.dart';
import 'package:acg_diary/services/sync/sync_conflict_report.dart';

/// 同步冲突记录：每次「云端和本地都有改动」时，把两边相对基线的变化逐条记下来。
///
/// 只读页面，不做任何同步动作 —— 要同步去「数据与备份 → WebDAV 同步」，
/// 这里只回答一个问题：那次冲突，**本机到底有哪些改动还没上传**。
class SyncConflictPage extends StatefulWidget {
  const SyncConflictPage({super.key});

  @override
  State<SyncConflictPage> createState() => _SyncConflictPageState();
}

class _SyncConflictPageState extends State<SyncConflictPage> {
  late Future<List<SyncConflictReport>> _reports = SyncConflictLog.load();

  void _reload() {
    setState(() => _reports = SyncConflictLog.load());
  }

  Future<void> _confirmClear() async {
    final confirmed = await KazumiDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: const Text('清空冲突记录？'),
        content: const Text('只会删除这些记录本身，不会影响任何番剧、日记或同步配置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await SyncConflictLog.clear();
    if (!mounted) return;
    KazumiDialog.showToast(context: context, message: '冲突记录已清空');
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: const Text('同步冲突记录'),
      body: FutureBuilder<List<SyncConflictReport>>(
        future: _reports,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: LoadingIndicator());
          }
          final reports = snapshot.data ?? const <SyncConflictReport>[];
          if (reports.isEmpty) {
            return const GeneralEmptyState(
              icon: Icons.sync_problem_rounded,
              title: '还没有冲突记录',
              // 说明清楚「什么时候才会有一条」，免得以为功能没生效。
              actions: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    '只有在「云端和本地都有改动」时才会记一条，'
                    '同一台设备单独用不会有记录。',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            );
          }
          return _ReportList(reports: reports, onClear: _confirmClear);
        },
      ),
    );
  }
}

class _ReportList extends StatelessWidget {
  const _ReportList({required this.reports, required this.onClear});

  final List<SyncConflictReport> reports;
  final Future<void> Function() onClear;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: reports.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '「本机未上传」是跟「上次同步成功时的本机内容」比的。'
                        '那份基线由每次同步成功后自动保存（压缩快照，约 200 KB，'
                        '只在本机、不参与备份）。只保留最近 $kMaxConflictReports 次冲突。',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: onClear,
                      icon: const Icon(Icons.clear_all_rounded, size: 18),
                      label: const Text('清空'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        final report = reports[index - 1];
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ReportCard(report: report),
            ),
          ),
        );
      },
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});

  final SyncConflictReport report;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = <String>[
      '本机 ${report.localCount} 条',
      '云端 ${report.remoteCount} 条',
      if (report.remoteDevice.isNotEmpty) '对方设备 ${report.remoteDevice}',
      if (report.remoteUpdatedAt > 0)
        '云端最后改于 ${conflictTimeLabel(report.remoteUpdatedAt)}',
    ].join(' · ');

    return TonalCard(
      child: ExpansionTile(
        tilePadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        // 卡片自己就是容器，ExpansionTile 不要再画一层底线和底色。
        shape: const Border(),
        collapsedShape: const Border(),
        backgroundColor: Colors.transparent,
        collapsedBackgroundColor: Colors.transparent,
        iconColor: colorScheme.onSurfaceVariant,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    conflictDateTimeLabel(report.at),
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _Chip(
                  text: report.outcome.isEmpty ? '未处理' : report.outcome,
                  // 有结果的用中性色，没结果的提示一下还能再同步。
                  background: report.outcome.isEmpty
                      ? colorScheme.tertiaryContainer
                      : colorScheme.surfaceContainerHighest,
                  foreground: report.outcome.isEmpty
                      ? colorScheme.onTertiaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              meta,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _headline,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        children: _buildBody(context),
      ),
    );
  }

  /// 折叠状态下也要能一眼看出「本机丢了多少、云端丢了多少」。
  String get _headline {
    if (!report.hasBaseline) {
      return '共 ${report.diffs.length} 处不同（没有基线，只能对比现值）';
    }
    final parts = <String>[
      '本机 ${report.localChanges} 处未上传',
      '云端 ${report.remoteChanges} 处改动',
      if (report.clashCount > 0) '${report.clashCount} 处改在同一字段',
    ];
    final suffix = report.truncated ? '（明细只展示前 $kMaxDiffsPerReport 条）' : '';
    return '${parts.join(' · ')}$suffix';
  }

  List<Widget> _buildBody(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final widgets = <Widget>[];

    if (!report.hasBaseline) {
      widgets.addAll(
        _section(
          title: '本机与云端不同',
          note: '这次没有可用的基线，只能对比两边现值 —— 看不出是谁改的。'
              '选一次「以谁为准」、同步成功后就会生成基线，之后就能列出'
              '「本机未上传」的逐条清单。',
          diffs: report.diffs,
          mode: _DiffMode.compare,
        ),
      );
      return widgets;
    }

    final local = report.localDiffs;
    final remoteOnly = report.remoteOnlyDiffs;
    if (local.isNotEmpty) {
      widgets.addAll(
        _section(
          title: '本机未上传 · ${report.localChanges} 条',
          note: report.baselineAt > 0
              ? '相对 ${conflictTimeLabel(report.baselineAt)} 那次同步成功的本机内容，'
                    '这些改动还没传上去。'
              : '相对上次同步成功时的本机内容，这些改动还没传上去。',
          diffs: local,
          mode: _DiffMode.local,
        ),
      );
    }
    if (remoteOnly.isNotEmpty) {
      widgets.addAll(
        _section(
          title: '云端已改 · ${report.remoteChanges} 条',
          note: '另一台设备改的，本机没碰过 —— 选「以本地为准」会把它们覆盖掉。',
          diffs: remoteOnly,
          mode: _DiffMode.remote,
        ),
      );
    }
    if (local.isEmpty && remoteOnly.isEmpty) {
      widgets.add(
        Text(
          '条数对不上，但没有能定位到具体记录的变化（多半是封面、配图这类派生字段）。',
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return widgets;
  }

  List<Widget> _section({
    required String title,
    required String note,
    required List<SyncRecordDiff> diffs,
    required _DiffMode mode,
  }) {
    final widgets = <Widget>[
      _SectionHeader(title: title, note: note),
    ];
    String? currentModule;
    for (final diff in diffs) {
      if (diff.module != currentModule) {
        currentModule = diff.module;
        widgets.add(_ModuleLabel(module: diff.module));
      }
      widgets.add(_DiffTile(diff: diff, mode: mode));
    }
    return widgets;
  }
}

enum _DiffMode {
  /// 本机未上传：基线 → 本机。
  local,

  /// 云端已改、本机没动：基线 → 云端。
  remote,

  /// 没有基线：本机 → 云端。
  compare,
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.note});

  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: textTheme.labelLarge?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            note,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ModuleLabel extends StatelessWidget {
  const _ModuleLabel({required this.module});

  final String module;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 2),
      child: Row(
        children: [
          Text(
            module,
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Container(height: 1, color: colorScheme.outlineVariant)),
        ],
      ),
    );
  }
}

class _DiffTile extends StatelessWidget {
  const _DiffTile({required this.diff, required this.mode});

  final SyncRecordDiff diff;
  final _DiffMode mode;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SelectionArea(
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    diff.title.isEmpty ? diff.id : diff.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ..._chips(colorScheme),
              ],
            ),
            if (_timeLine.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  _timeLine,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final field in diff.fields)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 76,
                      child: Text(
                        field.label,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        runSpacing: 2,
                        children: _fieldParts(field, colorScheme, textTheme),
                      ),
                    ),
                  ],
                ),
              ),
            if (diff.otherKeys.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '另有字段不同：${diff.otherKeys.join('、')}',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _chips(ColorScheme colorScheme) {
    final chips = <Widget>[];
    if (mode == _DiffMode.compare) {
      chips.add(
        _Chip(
          text: diff.hasLocal && diff.hasRemote
              ? '两边不同'
              : (diff.hasLocal ? '仅本机' : '仅云端'),
          background: colorScheme.tertiaryContainer,
          foreground: colorScheme.onTertiaryContainer,
        ),
      );
      return chips;
    }
    final kind = mode == _DiffMode.local ? diff.localKind : diff.remoteKind;
    final scenario = mode == _DiffMode.local ? '本机' : '云端';
    if (kind != null && kind != SyncChangeKind.modified) {
      chips.add(
        _Chip(
          text: '$scenario${kind.label}',
          background: colorScheme.tertiaryContainer,
          foreground: colorScheme.onTertiaryContainer,
        ),
      );
    }
    if (mode == _DiffMode.local && diff.bothChanged) {
      chips.add(
        _Chip(
          text: diff.clash ? '撞在同一字段' : '云端也改了',
          background: diff.clash
              ? colorScheme.errorContainer
              : colorScheme.surfaceContainerHighest,
          foreground: diff.clash
              ? colorScheme.onErrorContainer
              : colorScheme.onSurfaceVariant,
        ),
      );
    }
    return chips;
  }

  /// 时间行：只列这一组有意义的时刻。字段级时间没有（库里不存），
  /// 这里给的是每条记录最后一次被改动的时刻。
  String get _timeLine {
    final parts = <String>[];
    void add(String label, int value) {
      final text = conflictTimeLabel(value);
      if (text.isNotEmpty) parts.add('$label $text');
    }

    switch (mode) {
      case _DiffMode.local:
        if (diff.hasBase) add('基线', diff.baseUpdatedAt);
        add('本机', diff.localUpdatedAt);
        if (diff.bothChanged) add('云端', diff.remoteUpdatedAt);
      case _DiffMode.remote:
        if (diff.hasBase) add('基线', diff.baseUpdatedAt);
        add('云端', diff.remoteUpdatedAt);
      case _DiffMode.compare:
        add('本机', diff.localUpdatedAt);
        add('云端', diff.remoteUpdatedAt);
    }
    return parts.join(' · ');
  }

  List<Widget> _fieldParts(
    SyncFieldDiff field,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    final arrow = Icon(
      Icons.arrow_right_alt_rounded,
      size: 16,
      color: colorScheme.onSurfaceVariant,
    );
    final from = mode == _DiffMode.compare ? field.localText : field.baseText;
    final to = mode == _DiffMode.local ? field.localText : field.remoteText;
    final parts = <Widget>[
      if (from.isNotEmpty)
        Text(
          from,
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
            decoration: TextDecoration.lineThrough,
          ),
        ),
      if (from.isNotEmpty) arrow,
      Text(to, style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
    ];
    // 撞车时把另一边的值也摆出来，不然只知道「都改了」但对不上号。
    if (field.clash) {
      parts.add(
        _Chip(
          text: mode == _DiffMode.local
              ? '云端 ${field.remoteText}'
              : '本机 ${field.localText}',
          background: colorScheme.errorContainer,
          foreground: colorScheme.onErrorContainer,
        ),
      );
    }
    return parts;
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.text,
    required this.background,
    required this.foreground,
  });

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
        ),
      ),
    );
  }
}
