import 'package:flutter/material.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/services/library/library_store.dart';

/// 追番按钮，语义已经换成「数据库入口」：
///
/// - 未入库：显示「添加」，菜单是四个入库状态；
/// - 已入库：显示当前状态，菜单可改状态，底部可「移出数据库」。
///
/// 只写 AcgDiary 自己的 LibraryStore，不再动 Kazumi 原来的追番表。
class CollectButton extends StatefulWidget {
  const CollectButton({
    super.key,
    required this.bangumiItem,
    this.color = Colors.white,
    this.onOpen,
    this.onClose,
  }) : _isExtended = false;

  const CollectButton.extend({
    super.key,
    required this.bangumiItem,
    this.color = Colors.white,
    this.onOpen,
    this.onClose,
  }) : _isExtended = true;

  final BangumiItem bangumiItem;
  final Color color;
  final bool _isExtended;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  State<CollectButton> createState() => _CollectButtonState();
}

class _CollectButtonState extends State<CollectButton> {
  /// 「添加到数据库」时的状态顺序。放进来的都是「以后要看」的四种，
  /// 不含「抛弃」—— 刚加进库就说不要了，直接不加即可。
  static const _addOrder = [
    AnimeStatus.watching,
    AnimeStatus.wantToWatch,
    AnimeStatus.watched,
    AnimeStatus.paused,
  ];

  AnimeEntry? get _entry =>
      LibraryStore.instance.animeByBangumiId(widget.bangumiItem.id);

  @override
  void initState() {
    super.initState();
    LibraryStore.instance.addListener(_onLibraryChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  IconData _iconFor(AnimeStatus? status) {
    if (status == null) return Icons.add_circle_outline;
    return switch (status) {
      AnimeStatus.watching => Icons.play_circle_outline,
      AnimeStatus.wantToWatch => Icons.star_rounded,
      AnimeStatus.watched => Icons.done,
      AnimeStatus.paused => Icons.pause_circle_outline,
      AnimeStatus.dropped => Icons.block,
    };
  }

  String _labelFor(AnimeStatus? status) => status == null ? '添加' : status.label;

  Future<void> _addToLibrary(AnimeStatus status) async {
    final existing = _entry;
    if (existing != null) {
      await _setStatus(status);
      return;
    }
    final entry = AnimeEntry.fromBangumi(
      widget.bangumiItem,
      status: status,
      source: 'bangumi',
    );
    await LibraryStore.instance.saveAnime(entry);
    if (!mounted) return;
    KazumiDialog.showToast(message: '已添加 · ${status.label}');
  }

  Future<void> _setStatus(AnimeStatus status) async {
    final entry = _entry;
    if (entry == null || entry.status == status) return;
    await LibraryStore.instance.setAnimeStatus(entry.key, status);
    if (!mounted) return;
    KazumiDialog.showToast(message: '已改为「${status.label}」');
  }

  Future<void> _remove() async {
    final entry = _entry;
    if (entry == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移出数据库？'),
        content: Text('「${entry.displayTitle}」会从数据库移除，关联日记仍保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('移出数据库'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await LibraryStore.instance.deleteAnime(entry.key);
    if (!mounted) return;
    KazumiDialog.showToast(message: '已移出数据库');
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final status = entry?.status;
    final label = _labelFor(status);

    return KazumiMenuButton(
      onClose: widget.onClose,
      onOpen: widget.onOpen,
      crossAxisUnconstrained: false,
      builder: (context, toggle) => widget._isExtended
          ? FilledButton.icon(
              onPressed: toggle,
              icon: Icon(_iconFor(status)),
              label: Text(label),
            )
          : IconButton(
              onPressed: toggle,
              tooltip: label,
              icon: Icon(_iconFor(status), color: widget.color),
            ),
      menuChildren: entry == null
          ? [
              for (final item in _addOrder)
                KazumiMenuItem(
                  label: item.label,
                  leadingIcon: Icon(_iconFor(item), size: 18),
                  onPressed: () => _addToLibrary(item),
                ),
            ]
          : [
              for (final item in AnimeStatus.values)
                KazumiMenuItem(
                  label: item.label,
                  leadingIcon: Icon(_iconFor(item), size: 18),
                  selected: item == status,
                  onPressed: () => _setStatus(item),
                ),
              KazumiMenuItem(
                label: '移出数据库',
                leadingIcon: const Icon(Icons.delete_outline, size: 18),
                destructive: true,
                onPressed: _remove,
              ),
            ],
    );
  }
}
