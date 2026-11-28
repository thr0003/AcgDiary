import 'dart:async';

import 'package:flutter/material.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/library/library_store.dart';

/// 弹一个「添加番剧」对话框：只列名字，点一下直接追加到计划末尾。
///
/// [prepend] 传给 [LibraryStore.addAnimeToPlan]：计划表当前是倒序时传 true，
/// 新条目在视图里仍然落在最下方。
Future<void> showPlanSearchDialog(
  BuildContext context,
  String planId, {
  bool prepend = false,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => PlanSearchDialog(planId: planId, prepend: prepend),
  );
}

class PlanSearchDialog extends StatefulWidget {
  const PlanSearchDialog({
    super.key,
    required this.planId,
    this.prepend = false,
  });

  final String planId;
  final bool prepend;

  @override
  State<PlanSearchDialog> createState() => _PlanSearchDialogState();
}

class _PlanSearchDialogState extends State<PlanSearchDialog> {
  final TextEditingController _controller = TextEditingController();
  final Set<int> _adding = {};
  List<BangumiItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _lastKeyword = '';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    LibraryStore.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onChanged);
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onQueryChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    final text = value.trim();
    if (text.isEmpty) {
      setState(() {
        _results = const [];
        _searched = false;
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

  bool _inPlan(BangumiItem item) {
    final entry = LibraryStore.instance.animeByBangumiId(item.id);
    final plan = LibraryStore.instance.planById(widget.planId);
    if (entry == null || plan == null) return false;
    return plan.contains(entry.key);
  }

  Future<void> _add(BangumiItem item) async {
    final plan = LibraryStore.instance.planById(widget.planId);
    if (plan == null) return;
    if (_adding.contains(item.id)) return;
    setState(() => _adding.add(item.id));
    try {
      var entry = LibraryStore.instance.animeByBangumiId(item.id);
      if (entry == null) {
        var detail = item;
        final fetched = await BangumiApi.getBangumiInfoByID(item.id);
        if (fetched != null) detail = fetched;
        entry = await LibraryStore.instance.saveAnime(
          AnimeEntry.fromBangumi(
            detail,
            status: AnimeStatus.wantToWatch,
            source: 'search',
          ),
        );
      }
      final added = await LibraryStore.instance.addAnimeToPlan(
        plan.id,
        entry.key,
        prepend: widget.prepend,
      );
      if (!mounted) return;
      KazumiDialog.showToast(message: added ? '已添加到计划' : '已经在计划里了');
    } finally {
      if (mounted) setState(() => _adding.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final height = (MediaQuery.sizeOf(context).height * 0.7).clamp(
      300.0,
      520.0,
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 440,
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
              child: Row(
                children: [
                  Icon(Icons.search, size: 18, color: colors.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      style: theme.textTheme.bodyMedium,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '搜索番剧名',
                        border: InputBorder.none,
                      ),
                      onChanged: _onQueryChanged,
                      onSubmitted: _search,
                    ),
                  ),
                  if (_controller.text.isNotEmpty)
                    IconButton(
                      tooltip: '清空',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () {
                        _controller.clear();
                        setState(() {
                          _results = const [];
                          _searched = false;
                        });
                      },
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
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(child: _buildBody(theme)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Center(child: LoadingIndicator());
    }
    if (!_searched) {
      return _hint(theme, Icons.search, '输入番剧名搜索');
    }
    if (_results.isEmpty) {
      return _hint(theme, Icons.search_off, '没有找到「$_lastKeyword」');
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: _results.length,
      separatorBuilder: (_, _) =>
          const Divider(height: 1, indent: 14, endIndent: 14),
      itemBuilder: (context, index) {
        final item = _results[index];
        final busy = _adding.contains(item.id);
        final added = _inPlan(item);
        final name = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
        return InkWell(
          onTap: busy || added ? null : () => _add(item),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: added
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                if (busy)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (added)
                  Icon(Icons.check, size: 17, color: theme.colorScheme.primary)
                else
                  Icon(
                    Icons.add,
                    size: 17,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        );
      },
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
