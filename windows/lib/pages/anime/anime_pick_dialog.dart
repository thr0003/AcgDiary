import 'dart:async';

import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';

/// 选番结果：一条 Bangumi 条目。
///
/// 原来还能返回一张本地图片（本地建档），该入口已按需求删掉 ——
/// 本软件的「导入本地图片」只留给日记。
class AnimePickResult {
  const AnimePickResult.anime(this.anime);

  final BangumiItem anime;
}

/// 详情页的「重新映射到番剧」用的选番弹窗。
///
/// 样式与从夯到拉 / 最佳盘点的选番弹窗一致：纯名字列表，点一下即选中。
/// [isAdded] 只用来打勾（库里已有），不会禁用点击 —— 点已有的条目就是
/// 跳到它自己的详情页，由调用方处理。
/// [currentId] 是当前正在编辑的那条档案的 Bangumi ID，列表里标成「当前」，
/// 点它就是重新拉取这一条的客观信息（用来补封面、补简介）。
Future<AnimePickResult?> showAnimePickDialog(
  BuildContext context, {
  String title = '添加番剧',
  int? currentId,
  bool Function(int bangumiId)? isAdded,
}) {
  return showDialog<AnimePickResult>(
    context: context,
    barrierDismissible: true,
    builder: (_) => AnimePickDialog(
      title: title,
      currentId: currentId,
      isAdded: isAdded,
    ),
  );
}

class AnimePickDialog extends StatefulWidget {
  const AnimePickDialog({
    super.key,
    this.title = '添加番剧',
    this.currentId,
    this.isAdded,
  });

  final String title;
  final int? currentId;
  final bool Function(int bangumiId)? isAdded;

  @override
  State<AnimePickDialog> createState() => _AnimePickDialogState();
}

class _AnimePickDialogState extends State<AnimePickDialog> {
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
                      widget.title,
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
              suffixIcon: _controller.text.isEmpty
                  ? null
                  : IconButton(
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
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 14, endIndent: 14),
                  itemBuilder: (context, index) {
                    final item = _results[index];
                    final isCurrent =
                        widget.currentId != null && item.id == widget.currentId;
                    final added = widget.isAdded?.call(item.id) ?? false;
                    final name = item.nameCn.trim().isEmpty
                        ? item.name
                        : item.nameCn;
                    return InkWell(
                      onTap: () => Navigator.of(
                        context,
                      ).pop(AnimePickResult.anime(item)),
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
                            if (isCurrent)
                              Text(
                                '当前',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.primary,
                                ),
                              )
                            else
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
