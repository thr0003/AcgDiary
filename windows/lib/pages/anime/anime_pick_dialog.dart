import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/widgets/widget_cover_service.dart';

/// 选番结果：二选一，要么是一条 Bangumi 条目，要么是一张本地图片。
class AnimePickResult {
  const AnimePickResult.anime(this.anime) : localImagePath = null;

  const AnimePickResult.localImage(this.localImagePath) : anime = null;

  final BangumiItem? anime;
  final String? localImagePath;
}

/// 数据库页的「添加番剧」/ 详情页的「重新映射到番剧」共用的选番弹窗。
///
/// 样式与从夯到拉 / 最佳盘点的选番弹窗一致：纯名字列表，点一下即选中。
/// [isAdded] 只用来打勾（库里已有），不会禁用点击 —— 点已有的条目就是
/// 跳到它自己的详情页，由调用方处理。
/// [currentId] 是当前正在编辑的那条档案的 Bangumi ID，列表里标成「当前」，
/// 点它就是重新拉取这一条的客观信息（用来补封面、补简介）。
Future<AnimePickResult?> showAnimePickDialog(
  BuildContext context, {
  String title = '添加番剧',
  bool showLocalTab = true,
  int? currentId,
  bool Function(int bangumiId)? isAdded,
}) {
  return showDialog<AnimePickResult>(
    context: context,
    barrierDismissible: true,
    builder: (_) => AnimePickDialog(
      title: title,
      showLocalTab: showLocalTab,
      currentId: currentId,
      isAdded: isAdded,
    ),
  );
}

class AnimePickDialog extends StatefulWidget {
  const AnimePickDialog({
    super.key,
    this.title = '添加番剧',
    this.showLocalTab = true,
    this.currentId,
    this.isAdded,
  });

  final String title;
  final bool showLocalTab;
  final int? currentId;
  final bool Function(int bangumiId)? isAdded;

  @override
  State<AnimePickDialog> createState() => _AnimePickDialogState();
}

class _AnimePickDialogState extends State<AnimePickDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: widget.showLocalTab ? 2 : 1,
    vsync: this,
  );
  final TextEditingController _controller = TextEditingController();
  List<BangumiItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _lastKeyword = '';
  Timer? _debounce;
  String? _localPath;
  bool _copying = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _tabs.dispose();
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

  Future<void> _pickLocal() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null || path.isEmpty || !File(path).existsSync()) return;
    if (!mounted) return;
    setState(() => _localPath = path);
  }

  Future<void> _confirmLocal() async {
    final path = _localPath;
    if (path == null || _copying) return;
    setState(() => _copying = true);
    final copied = await WidgetCoverService.copyLocalImage(path);
    if (!mounted) return;
    if (copied.isEmpty) {
      setState(() => _copying = false);
      KazumiDialog.showToast(message: '复制图片失败');
      return;
    }
    Navigator.of(context).pop(AnimePickResult.localImage(copied));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
            if (widget.showLocalTab)
              TabBar(
                controller: _tabs,
                labelColor: colors.primary,
                tabs: const [Tab(text: '搜索番剧'), Tab(text: '本地图片')],
              ),
            Expanded(
              child: widget.showLocalTab
                  ? TabBarView(
                      controller: _tabs,
                      children: [_buildSearchTab(theme), _buildLocalTab(theme)],
                    )
                  : _buildSearchTab(theme),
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

  Widget _buildLocalTab(ThemeData theme) {
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          const Spacer(),
          GestureDetector(
            onTap: _pickLocal,
            child: Container(
              width: 140,
              height: 186,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.outlineVariant),
                image: _localPath == null
                    ? null
                    : DecorationImage(
                        image: FileImage(File(_localPath!)),
                        fit: BoxFit.cover,
                      ),
              ),
              child: _localPath == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 30,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        Text('选择图片', style: theme.textTheme.bodySmall),
                      ],
                    )
                  : null,
            ),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _localPath == null || _copying ? null : _confirmLocal,
              child: Text(_copying ? '处理中…' : '确定'),
            ),
          ),
        ],
      ),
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
