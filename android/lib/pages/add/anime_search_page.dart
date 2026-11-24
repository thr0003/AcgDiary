import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/empty_state_widget.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/pages/anime/anime_detail_page.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/library/library_store.dart';

/// 搜索番剧并入库（入库方式之一）。
class AnimeSearchPage extends StatefulWidget {
  const AnimeSearchPage({super.key, this.initialKeyword, this.initialTag});

  /// 带关键词进入（搜索入口 / 深链）。
  final String? initialKeyword;

  /// 带标签进入（详情页点标签，按标签筛番剧）。
  final String? initialTag;

  @override
  State<AnimeSearchPage> createState() => _AnimeSearchPageState();
}

class _AnimeSearchPageState extends State<AnimeSearchPage> {
  final TextEditingController _controller = TextEditingController();
  List<BangumiItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _lastKeyword = '';
  final Set<int> _adding = {};

  @override
  void initState() {
    super.initState();
    final tag = widget.initialTag?.trim() ?? '';
    final keyword = widget.initialKeyword?.trim() ?? '';
    if (tag.isNotEmpty) {
      _controller.text = tag;
      WidgetsBinding.instance.addPostFrameCallback((_) => _search('', tags: [tag]));
    } else if (keyword.isNotEmpty) {
      _controller.text = keyword;
      WidgetsBinding.instance.addPostFrameCallback((_) => _search(keyword));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String keyword, {List<String> tags = const []}) async {
    final text = keyword.trim();
    // 只有标签时关键词可以为空，两者都空才不查。
    if (text.isEmpty && tags.isEmpty) return;
    setState(() {
      _loading = true;
      _searched = true;
      _lastKeyword = text.isNotEmpty ? text : tags.first;
    });
    final page = await BangumiApi.bangumiSearch(text, tags: tags);
    if (!mounted) return;
    setState(() {
      _results = page?.items ?? const [];
      _loading = false;
    });
  }

  Future<void> _add(BangumiItem item) async {
    if (_adding.contains(item.id)) return;
    setState(() => _adding.add(item.id));
    try {
      var detail = item;
      final fetched = await BangumiApi.getBangumiInfoByID(item.id);
      if (fetched != null) detail = fetched;
      final existing = LibraryStore.instance.animeByBangumiId(item.id);
      final entry = existing ??
          AnimeEntry.fromBangumi(
            detail,
            status: AnimeStatus.wantToWatch,
            source: 'search',
          );
      final saved = await LibraryStore.instance.saveAnime(entry);
      if (!mounted) return;
      KazumiDialog.showToast(
        message: existing == null ? '已加入「想看」' : '资料库里已经有这部番了',
      );
      await context.pushNamed('/animeDetail/',
          arguments: AnimeDetailArgs(key: saved.key));
      if (mounted) Navigator.of(context).maybePop();
    } finally {
      if (mounted) setState(() => _adding.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: SysAppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: '搜索番剧（Bangumi）',
            border: InputBorder.none,
          ),
          onSubmitted: _search,
        ),
        actions: [
          IconButton(
            tooltip: '搜索',
            icon: const Icon(Icons.search),
            onPressed: () => _search(_controller.text),
          ),
        ],
      ),
      body: _buildBody(theme),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Center(child: LoadingIndicator());
    }
    if (!_searched) {
      return GeneralEmptyState(
        icon: Icons.travel_explore_outlined,
        title: '输入番剧名开始搜索',
        actions: [
          Text(
            '数据来自 Bangumi，可在设置里切换官方 API / 镜像',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      );
    }
    if (_results.isEmpty) {
      return GeneralEmptyState(
        icon: Icons.search_off,
        title: '没有找到「$_lastKeyword」',
        actions: const [],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: _results.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = _results[index];
        final url = item.images['large'] ??
            item.images['common'] ??
            item.images['medium'] ??
            '';
        final busy = _adding.contains(item.id);
        return Material(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            // 搜索进的是 Bangumi 详情页；入库由右侧 + 单独负责。
            onTap: () => context.pushNamed('/info/', arguments: item),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 54,
                      height: 76,
                      child: EntryCover(
                        url: url,
                        placeholderColor:
                            theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.nameCn.trim().isEmpty ? item.name : item.nameCn,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (item.airDate.isNotEmpty) item.airDate,
                            if (item.ratingScore > 0)
                              '${item.ratingScore.toStringAsFixed(1)} 分',
                          ].join(' · '),
                          style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : GestureDetector(
                          onTap: () => _add(item),
                          child: Icon(Icons.add_circle_outline,
                              color: theme.colorScheme.primary),
                        ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
