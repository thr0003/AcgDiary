import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';

/// 盘点的选番弹窗：计划表同款（纯名字列表、点一下即选、弹窗不关也能连续选）。
///
/// 选出来的是 [BangumiItem]，调用方负责缓存封面并落进自己的数据里，
/// **不写数据库档案**。
Future<BangumiItem?> showWidgetAnimePicker(
  BuildContext context, {
  bool Function(int bangumiId)? isAdded,
  String title = '搜索番剧',
}) {
  return showDialog<BangumiItem>(
    context: context,
    barrierDismissible: true,
    builder: (_) => WidgetAnimePicker(
      isAdded: isAdded,
      title: title,
    ),
  );
}

class WidgetAnimePicker extends StatefulWidget {
  const WidgetAnimePicker({super.key, this.isAdded, this.title = '搜索番剧'});

  final bool Function(int bangumiId)? isAdded;
  final String title;

  @override
  State<WidgetAnimePicker> createState() => _WidgetAnimePickerState();
}

class _WidgetAnimePickerState extends State<WidgetAnimePicker> {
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
        final added = widget.isAdded?.call(item.id) ?? false;
        final name = item.nameCn.trim().isEmpty ? item.name : item.nameCn;
        return InkWell(
          onTap: () => Navigator.of(context).pop(item),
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
                if (added)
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

/// 选一张本地图片，返回原路径（复制进私有目录由调用方负责）。
Future<String?> pickLocalImagePath() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.image,
    allowMultiple: false,
    withData: false,
  );
  if (result == null || result.files.isEmpty) return null;
  final path = result.files.first.path;
  if (path == null || path.isEmpty) return null;
  if (!File(path).existsSync()) return null;
  return path;
}
