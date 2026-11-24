import 'package:flutter/material.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/services/library/library_store.dart';

/// 手动建档：搜索不到或不想走 Bangumi 时，从这里直接写一条档案。
///
/// 只要求标题，其余字段可以留空以后再补。
Future<AnimeEntry?> showAnimeAddSheet(BuildContext context) async {
  return showModalBottomSheet<AnimeEntry>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => const _AnimeAddSheet(),
  );
}

class _AnimeAddSheet extends StatefulWidget {
  const _AnimeAddSheet();

  @override
  State<_AnimeAddSheet> createState() => _AnimeAddSheetState();
}

class _AnimeAddSheetState extends State<_AnimeAddSheet> {
  final _titleCn = TextEditingController();
  final _titleOriginal = TextEditingController();
  final _coverUrl = TextEditingController();
  final _airDate = TextEditingController();

  AnimeStatus _status = AnimeStatus.watching;
  bool _saving = false;

  @override
  void dispose() {
    _titleCn.dispose();
    _titleOriginal.dispose();
    _coverUrl.dispose();
    _airDate.dispose();
    super.dispose();
  }

  Future<void> _pickAirDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_airDate.text.trim()) ?? now,
      firstDate: DateTime(1950),
      lastDate: DateTime(now.year + 5),
      helpText: '选择放送日期',
    );
    if (picked == null) return;
    setState(() {
      _airDate.text =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    });
  }

  Future<void> _save() async {
    final title = _titleCn.text.trim().isEmpty
        ? _titleOriginal.text.trim()
        : _titleCn.text.trim();
    if (title.isEmpty) {
      KazumiDialog.showToast(message: '至少填一个标题');
      return;
    }
    if (_saving) return;
    setState(() => _saving = true);
    final now = DateTime.now().millisecondsSinceEpoch;
    final airDate = _airDate.text.trim();
    final parsed = DateTime.tryParse(airDate);
    final entry = AnimeEntry(
      key: 'local-$now',
      bangumiId: 0,
      titleCn: _titleCn.text.trim(),
      titleOriginal: _titleOriginal.text.trim(),
      coverUrl: _coverUrl.text.trim(),
      airDate: airDate,
      airWeekday: parsed == null ? 0 : parsed.weekday,
      status: _status,
      source: 'local',
      createdAt: now,
      updatedAt: now,
      statusUpdatedAt: now,
    );
    final saved = await LibraryStore.instance.saveAnime(entry);
    if (!mounted) return;
    Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('手动添加番剧', style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: _titleCn,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '中文标题',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _titleOriginal,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '原名（可留空）',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _coverUrl,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '封面图片地址（可留空）',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _airDate,
              readOnly: true,
              onTap: _pickAirDate,
              decoration: InputDecoration(
                labelText: '放送日期（可留空）',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: _pickAirDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text('状态', style: theme.textTheme.labelLarge),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final status in AnimeStatus.values)
                  ChoiceChip(
                    label: Text(status.label),
                    selected: _status == status,
                    onSelected: (_) => setState(() => _status = status),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
