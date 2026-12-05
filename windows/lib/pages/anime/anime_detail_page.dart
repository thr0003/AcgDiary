import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/header_blur_background.dart';
import 'package:acg_diary/bean/widget/kazumi_menu.dart';
import 'package:acg_diary/bean/widget/tonal_card.dart';
import 'package:acg_diary/bean/widget/entry_cover.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/bangumi/bangumi_tag.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/modules/entry/review_bubble.dart';
import 'package:acg_diary/pages/anime/anime_pick_dialog.dart';
import 'package:acg_diary/pages/diary/diary_editor_page.dart';
import 'package:acg_diary/pages/plan/add_to_plan_dialog.dart';
import 'package:acg_diary/request/apis/bangumi_api.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/utils/kf_date.dart';
import 'package:acg_diary/utils/status_date_fill.dart';
import 'package:acg_diary/utils/theme.dart';

class AnimeDetailArgs {
  const AnimeDetailArgs({required this.key});

  final String key;
}

/// 番剧详情：客观信息只读展示，「我的记录」是唯一可编辑区。
class AnimeDetailPage extends StatefulWidget {
  const AnimeDetailPage({super.key, required this.entryKey});

  final String entryKey;

  @override
  State<AnimeDetailPage> createState() => _AnimeDetailPageState();
}

/// 编辑中的一条简评气泡（文本用 controller 承载，避免每次输入重建）。
class _ReviewDraft {
  _ReviewDraft({
    required this.id,
    required this.date,
    String text = '',
    this.onBlur,
  }) : controller = TextEditingController(text: text) {
    focusNode = FocusNode();
    focusNode.addListener(_handleFocus);
  }

  final String id;
  final String date;
  final TextEditingController controller;
  late final FocusNode focusNode;
  final VoidCallback? onBlur;

  /// 是否处于输入态。
  ///
  /// 气泡平时是**只读文本**，只有点右上角三点的「修改」、或者刚点加号新增
  /// 时才切成输入框并聚焦 —— 入口只有这两个，点气泡本身不进入编辑。
  /// 一失焦（点别处、点另一条气泡）就自动退回只读态。
  final ValueNotifier<bool> editing = ValueNotifier(false);

  String get text => controller.text.trim();

  void _handleFocus() {
    if (!focusNode.hasFocus) {
      editing.value = false;
      onBlur?.call();
    }
  }

  void dispose() {
    focusNode.removeListener(_handleFocus);
    focusNode.dispose();
    controller.dispose();
    editing.dispose();
  }
}

class _PendingDeletion {
  _PendingDeletion({required this.draft, required this.index});

  final _ReviewDraft draft;
  final int index;
}

class _AnimeDetailPageState extends State<AnimeDetailPage> {
  static const Duration _undoWindow = Duration(seconds: 5);

  AnimeEntry? _entry;
  late AnimeStatus _status;
  late String _startDate;
  late String _finishDate;
  int _approxYear = 0;
  int _approxMonth = 0;
  int _approxDay = 0;
  int _finishApproxYear = 0;
  int _finishApproxMonth = 0;
  int _finishApproxDay = 0;
  final TextEditingController _rating = TextEditingController();
  final FocusNode _ratingFocus = FocusNode();
  List<_ReviewDraft> _reviews = const [];
  List<String> _personalTags = const [];
  _PendingDeletion? _pendingDeletion;
  Timer? _undoTimer;
  /// 有文本正在输入、还没失焦落库。library 刷新时据此跳过重建草稿。
  bool _dirty = false;
  /// 正在写库：防重入，并让自己的 notifyListeners 不再触发 reload。
  bool _saving = false;
  bool _commitQueued = false;
  bool _remapping = false;
  bool _refreshingInfo = false;
  bool _reviewsExpanded = false;

  @override
  void initState() {
    super.initState();
    _load();
    _ratingFocus.addListener(_onRatingFocusChanged);
    LibraryStore.instance.addListener(_onLibraryChanged);
  }

  @override
  void dispose() {
    LibraryStore.instance.removeListener(_onLibraryChanged);
    _ratingFocus.removeListener(_onRatingFocusChanged);
    _undoTimer?.cancel();
    _rating.dispose();
    _ratingFocus.dispose();
    _pendingDeletion?.draft.dispose();
    for (final draft in _reviews) {
      draft.dispose();
    }
    super.dispose();
  }

  void _load() {
    final entry = LibraryStore.instance.animeByKey(widget.entryKey);
    _entry = entry;
    if (entry == null) return;
    // 用户正在编辑时不要把草稿覆盖掉。
    if (_dirty) return;
    _status = entry.status;
    _startDate = entry.startDate;
    _finishDate = entry.finishDate;
    _approxYear = entry.approxYear;
    _approxMonth = entry.approxMonth;
    _approxDay = entry.approxDay;
    _finishApproxYear = entry.finishApproxYear;
    _finishApproxMonth = entry.finishApproxMonth;
    _finishApproxDay = entry.finishApproxDay;
    _personalTags = List<String>.of(entry.personalTags);
    _rating.text = entry.personalRating >= 0
        ? entry.personalRating.toStringAsFixed(1)
        : '';
    _replaceReviews([
      for (final bubble in entry.sortedReviews)
        _ReviewDraft(
          id: bubble.id,
          date: bubble.date,
          text: bubble.text,
          onBlur: () => _commitTyping(),
        ),
    ]);
  }

  void _onLibraryChanged() {
    if (!mounted) return;
    // 自己写库触发的通知：本地编辑态已是最新，跳过重建免得打断输入。
    if (_saving) return;
    setState(_load);
  }

  /// 换掉整组气泡草稿；旧 controller 等这一帧画完再销毁，避免输入框还在用。
  void _replaceReviews(List<_ReviewDraft> drafts) {
    final old = _reviews;
    _reviews = drafts;
    if (old.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final draft in old) {
        draft.dispose();
      }
    });
  }

  void _disposeLater(_ReviewDraft draft) {
    WidgetsBinding.instance.addPostFrameCallback((_) => draft.dispose());
  }

  void _onRatingFocusChanged() {
    if (!_ratingFocus.hasFocus) _commitTyping(rating: true);
  }

  /// 日期默认走输入模式：直接敲 2022.1.1。
  Future<void> _pickDate({required bool start}) async {
    final current = start ? _startDate : _finishDate;
    final picked = await _askDate(
      title: start ? '设置开始看的日期' : '设置看完的日期',
      initial: current,
      onApprox: () => _pickApproxDate(start: start),
    );
    if (picked == null || !mounted) return;
    setState(() {
      // 只清掉这一项的模糊日期，另一项保持原样。
      if (start) {
        _approxYear = 0;
        _approxMonth = 0;
        _approxDay = 0;
        _startDate = formatYmd(picked);
      } else {
        _finishApproxYear = 0;
        _finishApproxMonth = 0;
        _finishApproxDay = 0;
        _finishDate = formatYmd(picked);
      }
    });
    _persist();
  }

  Future<DateTime?> _askDate({
    required String title,
    required String initial,
    required VoidCallback onApprox,
  }) async {
    final controller = TextEditingController(text: formatDotDate(initial));
    String? error;
    final result = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void submit() {
            final parsed = parseLooseDate(controller.text);
            final limit = DateTime.now().year + 5;
            if (parsed == null) {
              setDialogState(() => error = '格式不对，用 2022.1.1 这种写法');
              return;
            }
            if (parsed.year < 1950 || parsed.year > limit) {
              setDialogState(() => error = '年份要在 1950–$limit 之间');
              return;
            }
            Navigator.of(context).pop(parsed);
          }

          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 320,
              child: TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.datetime,
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  hintText: '示例：2000.1.1',
                  errorText: error,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  WidgetsBinding.instance.addPostFrameCallback((_) => onApprox());
                },
                child: const Text('记不清了'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              FilledButton(onPressed: submit, child: const Text('确定')),
            ],
          );
        },
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    return result;
  }

  /// 「记不清了？」：年月日分开填，填到哪一级算哪一级。
  ///
  /// 开始看 / 看完各有一套模糊日期，互不影响；缺的月 / 日补 1 组成一个
  /// 具体日期写进对应字段，仅供排序，界面上一律显示模糊文案。
  Future<void> _pickApproxDate({required bool start}) async {
    final nowYear = DateTime.now().year;
    final year = start ? _approxYear : _finishApproxYear;
    final month = start ? _approxMonth : _finishApproxMonth;
    final day = start ? _approxDay : _finishApproxDay;
    final yearController = TextEditingController(
      text: year > 0 ? '$year' : '',
    );
    final monthController = TextEditingController(
      text: month > 0 ? '$month' : '',
    );
    final dayController = TextEditingController(
      text: day > 0 ? '$day' : '',
    );
    final yearFocus = FocusNode();
    final monthFocus = FocusNode();
    final dayFocus = FocusNode();
    // 打开即落在第一个还没填的框；三个都填了就落「日」，光标放到末尾。
    final FocusNode targetFocus;
    final TextEditingController targetController;
    if (year <= 0) {
      targetFocus = yearFocus;
      targetController = yearController;
    } else if (month <= 0) {
      targetFocus = monthFocus;
      targetController = monthController;
    } else {
      targetFocus = dayFocus;
      targetController = dayController;
    }
    String? error;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      targetFocus.requestFocus();
      final text = targetController.text;
      if (text.isNotEmpty) {
        targetController.selection = TextSelection.collapsed(
          offset: text.length,
        );
      }
    });
    final result = await showDialog<({int year, int month, int day})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void submit() {
            // 一个都没填就按 2000 年算。
            final yearText = yearController.text.trim();
            final year = yearText.isEmpty ? 2000 : int.tryParse(yearText);
            if (year == null || year < 1950 || year > nowYear + 5) {
              setDialogState(
                () => error = '年份留空按 2000 算，否则要在 1950–${nowYear + 5} 之间',
              );
              return;
            }
            final monthText = monthController.text.trim();
            final dayText = dayController.text.trim();
            final month = monthText.isEmpty ? null : int.tryParse(monthText);
            if (monthText.isNotEmpty &&
                (month == null || month < 1 || month > 12)) {
              setDialogState(() => error = '月份填 1–12，不记得就留空');
              return;
            }
            // 缺省从日往上补：填了日却没填月，算无效。
            if (dayText.isNotEmpty && month == null) {
              setDialogState(() => error = '填了日就必须填月，不能只填日');
              return;
            }
            final day = dayText.isEmpty ? null : int.tryParse(dayText);
            if (day != null) {
              final lastDay = DateTime(year, month! + 1, 0).day;
              if (day < 1 || day > lastDay) {
                setDialogState(() => error = '$month 月只有 $lastDay 天');
                return;
              }
            }
            Navigator.of(
              context,
            ).pop((year: year, month: month ?? 0, day: day ?? 0));
          }

          final hintStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          );
          return AlertDialog(
            title: Text(start ? '开始看记不清啦？' : '看完记不清啦？'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '大致填一个就好，只填年份也行哦。',
                    style: hintStyle,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: _NumberField(
                          controller: yearController,
                          focusNode: yearFocus,
                          label: '年',
                          maxLength: 4,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: _NumberField(
                          controller: monthController,
                          focusNode: monthFocus,
                          label: '月',
                          maxLength: 2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: _NumberField(
                          controller: dayController,
                          focusNode: dayFocus,
                          label: '日',
                          maxLength: 2,
                        ),
                      ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              FilledButton(onPressed: submit, child: const Text('确定')),
            ],
          );
        },
      ),
    );
    for (final controller in [yearController, monthController, dayController]) {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
    for (final node in [yearFocus, monthFocus, dayFocus]) {
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
    }
    if (result == null || !mounted) return;

    // 缺的月 / 日一律补 1（占位日期，只影响排序）。
    final date = AnimeEntry.approxDateFor(
      result.year,
      result.month,
      result.day,
    );
    setState(() {
      if (start) {
        _approxYear = result.year;
        _approxMonth = result.month;
        _approxDay = result.day;
        _startDate = date;
      } else {
        _finishApproxYear = result.year;
        _finishApproxMonth = result.month;
        _finishApproxDay = result.day;
        _finishDate = date;
      }
    });
    _persist();
  }

  /// 清空前的通用确认弹窗：取消返回 false。
  Future<bool> _confirmClearDate() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确定清空这个日期吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// 清空「开始看」：具体日期和模糊日期一起清，另一项不动。
  Future<void> _clearStartDate() async {
    if (!await _confirmClearDate() || !mounted) return;
    setState(() {
      _approxYear = 0;
      _approxMonth = 0;
      _approxDay = 0;
      _startDate = '';
    });
    _persist();
  }

  /// 清空「看完」：具体日期和模糊日期一起清，另一项不动。
  Future<void> _clearFinishDate() async {
    if (!await _confirmClearDate() || !mounted) return;
    setState(() {
      _finishApproxYear = 0;
      _finishApproxMonth = 0;
      _finishApproxDay = 0;
      _finishDate = '';
    });
    _persist();
  }

  Future<void> _addPersonalTag() async {
    if (_personalTags.length >= 10) {
      KazumiDialog.showToast(message: '最多只能加 10 个标签');
      return;
    }
    final controller = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加标签'),
        content: SizedBox(
          width: 300,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 20,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: '标签名'),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (input == null || !mounted) return;
    final tag = input.trim();
    if (tag.isEmpty) return;
    if (_personalTags.any(
      (item) => item.toLowerCase() == tag.toLowerCase(),
    )) {
      KazumiDialog.showToast(message: '这个标签已经加过了');
      return;
    }
    if (_personalTags.length >= 10) {
      KazumiDialog.showToast(message: '最多只能加 10 个标签');
      return;
    }
    setState(() {
      _personalTags = [..._personalTags, tag];
    });
    _persist();
  }

  void _removePersonalTag(String tag) {
    setState(() {
      _personalTags = _personalTags.where((item) => item != tag).toList();
    });
    _persist();
  }

  void _addReview() {
    final now = DateTime.now();
    final draft = _ReviewDraft(
      id: '${now.microsecondsSinceEpoch}',
      date: formatYmd(now),
      onBlur: () => _commitTyping(),
    );
    // 新增就该能直接写：直接进输入态（气泡平时是只读文本）。
    draft.editing.value = true;
    setState(() {
      // 新日期在上、旧日期在下。
      _reviews = [draft, ..._reviews];
      _reviewsExpanded = true;
    });
    _persist();
    // 新增就该能直接写：等这一帧把气泡挂上去再抢焦点，
    // EditableText 拿到焦点后会自动把它滚进可视区。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || draft.focusNode.context == null) return;
      draft.focusNode.requestFocus();
    });
  }

  void _deleteReview(_ReviewDraft draft) {
    final index = _reviews.indexOf(draft);
    if (index < 0) return;
    final previous = _pendingDeletion;
    if (previous != null) {
      // 上一条撤销窗口还没过就又删一条：前一条立即生效。
      _disposeLater(previous.draft);
      _persist();
    }
    setState(() {
      _reviews = List<_ReviewDraft>.of(_reviews)..removeAt(index);
      _pendingDeletion = _PendingDeletion(draft: draft, index: index);
    });
    // 撤销窗口内不动库，到时自动落库；撤销则写回。
    _undoTimer?.cancel();
    _undoTimer = Timer(_undoWindow, () {
      if (!mounted) return;
      final pending = _pendingDeletion;
      setState(() => _pendingDeletion = null);
      if (pending != null) _disposeLater(pending.draft);
      _persist();
    });
  }

  void _undoDelete() {
    final pending = _pendingDeletion;
    if (pending == null) return;
    _undoTimer?.cancel();
    setState(() {
      final list = List<_ReviewDraft>.of(_reviews);
      final index = pending.index.clamp(0, list.length);
      list.insert(index, pending.draft);
      _reviews = list;
      _pendingDeletion = null;
    });
    _persist();
  }

  /// 看完早于开始看。
  ///
  /// 按两边「都填到的粒度」比较：只知道年份就只比年、知道到月就比年月，
  /// 避免「开始≈2022 年、看完≈2022.12」这种被误判。
  bool get _finishBeforeStart {
    final start = _momentOf(
      date: _startDate,
      approxYear: _approxYear,
      approxMonth: _approxMonth,
      approxDay: _approxDay,
    );
    final finish = _momentOf(
      date: _finishDate,
      approxYear: _finishApproxYear,
      approxMonth: _finishApproxMonth,
      approxDay: _finishApproxDay,
    );
    if (start == null || finish == null) return false;
    final level = start.level < finish.level ? start.level : finish.level;
    if (start.year != finish.year) return finish.year < start.year;
    if (level < 2) return false;
    if (start.month != finish.month) return finish.month < start.month;
    if (level < 3) return false;
    return finish.day < start.day;
  }

  /// 把一个日期（精确或模糊）化成可比较的年月日 + 精度（1 年 / 2 月 / 3 日）。
  ({int year, int month, int day, int level})? _momentOf({
    required String date,
    required int approxYear,
    required int approxMonth,
    required int approxDay,
  }) {
    if (approxYear > 0) {
      return (
        year: approxYear,
        month: approxMonth > 0 ? approxMonth : 1,
        day: approxDay > 0 ? approxDay : 1,
        level: approxDay > 0 ? 3 : (approxMonth > 0 ? 2 : 1),
      );
    }
    final parsed = DateTime.tryParse(date.trim());
    if (parsed == null) return null;
    return (year: parsed.year, month: parsed.month, day: parsed.day, level: 3);
  }

  /// 实时写库：任何一项「我的记录」改动后立即落库，不再有保存按钮。
  ///
  /// 正在打字的半截评分（如 `8.`）解析失败时保留库里的旧值，失焦时再
  /// 归一化显示；空简评气泡不入库。连续改动排队，避免并发写互相覆盖。
  Future<void> _persist({bool normalizeRating = false}) async {
    final entry = _entry;
    if (entry == null) return;
    if (_finishBeforeStart) {
      KazumiDialog.showToast(message: '看完日期早于开始看，先改一下日期');
      return;
    }
    if (_saving) {
      _commitQueued = true;
      return;
    }
    setState(() => _saving = true);

    final bubbles = [
      for (final draft in _reviews)
        if (draft.text.isNotEmpty)
          ReviewBubble(id: draft.id, date: draft.date, text: draft.text),
    ];
    final rawRating = _rating.text.trim();
    final parsedRating = double.tryParse(rawRating);
    final normalizedRating = parsedRating == null
        ? (rawRating.isEmpty ? -1.0 : entry.personalRating)
        : double.parse(parsedRating.clamp(0, 10).toStringAsFixed(1));
    final updated = entry.copyWith(
      status: _status,
      startDate: _startDate,
      finishDate: _finishDate,
      approxYear: _approxYear,
      approxMonth: _approxMonth,
      approxDay: _approxDay,
      finishApproxYear: _finishApproxYear,
      finishApproxMonth: _finishApproxMonth,
      finishApproxDay: _finishApproxDay,
      personalRating: normalizedRating,
      reviews: bubbles,
      personalTags: _personalTags,
    );
    final saved = await LibraryStore.instance.saveAnime(updated);
    if (!mounted) return;

    // 写库触发的通知在 _onLibraryChanged 里被 _saving 挡掉，这里手动同步
    // 最新 entry；打字中的草稿 controller 不动，避免打断输入。
    setState(() {
      _entry = saved;
      _saving = false;
      if (normalizeRating) {
        _rating.text = saved.personalRating >= 0
            ? saved.personalRating.toStringAsFixed(1)
            : '';
      }
    });
    if (_commitQueued) {
      _commitQueued = false;
      _persist();
    }
  }

  /// 文本正在输入：暂不写库，并挡住 library 刷新以免重建草稿。
  void _markTyping() {
    if (!_dirty) setState(() => _dirty = true);
  }

  /// 文本失焦：标记结束并立刻写库（评分顺带归一化显示）。
  ///
  /// 没改过就什么都不做 —— 现在点一下气泡再点空白处也会走失焦，
  /// 没必要为「只看了一眼」写一次库、跑一次同步。
  void _commitTyping({bool rating = false}) {
    if (!_dirty) return;
    setState(() => _dirty = false);
    _persist(normalizeRating: rating);
  }

  Future<void> _delete() async {
    final entry = _entry;
    if (entry == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条档案？'),
        content: Text('「${entry.displayTitle}」将从资料库移除。关联的日记会保留，但不再关联这部番。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await LibraryStore.instance.deleteAnime(entry.key);
    if (!mounted) return;
    context.pop();
  }

  Future<void> _addDiary() async {
    final entry = _entry;
    if (entry == null) return;
    await context.pushNamed(
      '/diaryEditor/',
      arguments: DiaryEditorArgs(animeKey: entry.key),
    );
    if (mounted) setState(_load);
  }

  /// 数据库条目必有 Bangumi ID，直接用本地档案拼一个 BangumiItem 进详情页。
  Future<void> _openBangumiInfo() async {
    final entry = _entry;
    if (entry == null || entry.bangumiId <= 0) return;
    await context.pushNamed('/info/', arguments: _toBangumiItem(entry));
  }

  /// 重新映射：把这条档案绑到另一个 Bangumi 条目。
  ///
  /// 只替换客观字段，`key` 与「我的记录」都不动 —— 计划表、日记、备份
  /// 全都按 key 引用，改 key 等于把那些引用全断开。
  ///
  /// 选中的就是当前这条自己时，等同于「重新拉取客观信息」：用来修
  /// 封面空白、简介 / 日期缺失的空壳档案（典型是导入时只带了名字）。
  Future<void> _remapAnime() async {
    final entry = _entry;
    if (entry == null || _remapping) return;
    final pick = await showAnimePickDialog(
      context,
      title: '重新映射到番剧',
      currentId: entry.bangumiId > 0 ? entry.bangumiId : null,
      isAdded: (id) {
        final exist = LibraryStore.instance.animeByBangumiId(id);
        return exist != null && exist.key != entry.key;
      },
    );
    if (pick == null || !mounted) return;
    final item = pick.anime;
    final sameTarget = item.id == entry.bangumiId;
    final duplicate = LibraryStore.instance.animeByBangumiId(item.id);
    if (duplicate != null && duplicate.key != entry.key) {
      KazumiDialog.showToast(message: '《${duplicate.displayTitle}》已经在库里了');
      return;
    }

    setState(() => _remapping = true);
    // 搜索结果是精简条目，拉一次详情再写，避免简介 / 标签被清空。
    var detail = item;
    var fetchedOk = false;
    final fetched = await BangumiApi.getBangumiInfoByID(item.id);
    if (fetched != null) {
      detail = fetched;
      fetchedOk = true;
    }
    if (!mounted) return;
    final newName = detail.nameCn.trim().isEmpty ? detail.name : detail.nameCn;
    final newCover = detail.images['large'] ?? detail.images['common'] ?? '';
    if (sameTarget && newCover.trim().isEmpty && entry.coverSource.isEmpty) {
      setState(() => _remapping = false);
      KazumiDialog.showToast(message: '没拉到封面，请检查网络后重试');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(sameTarget ? '重新获取客观信息？' : '重新映射到番剧？'),
        content: Text(
          sameTarget
              ? '「${entry.displayTitle}」的封面、简介、放送日期、评分、客观标签'
                    '会从 Bangumi 重新拉取并覆盖当前为空/旧的值。\n\n'
                    '状态、个人评分、日期、主观标签、简评都保留。'
              : '「${entry.displayTitle}」→「$newName」\n\n'
                    '客观信息（封面、简介、放送日期、评分、客观标签）会换成新的；'
                    '状态、个人评分、日期、主观标签、简评都保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(sameTarget ? '重新获取' : '重新映射'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      setState(() => _remapping = false);
      return;
    }
    final saved = await LibraryStore.instance.remapAnime(entry.key, detail);
    if (!mounted) return;
    setState(() => _remapping = false);
    if (saved == null) {
      KazumiDialog.showToast(message: '映射失败，这条档案已经不在了');
      return;
    }
    if (!fetchedOk) {
      KazumiDialog.showToast(message: '详情没拉全，已按搜索结果更新');
      return;
    }
    KazumiDialog.showToast(
      message: sameTarget ? '重新获取成功' : '已重新映射到《$newName》',
    );
  }

  /// 重新获取：不选番，直接用当前 `bangumiId` 拉一次详情覆盖客观信息。
  ///
  /// 走 `remapAnime` 的同 ID 分支，空值不覆盖旧值、本地封面保留。
  Future<void> _refreshInfo() async {
    final entry = _entry;
    if (entry == null || _refreshingInfo) return;
    if (entry.bangumiId <= 0) {
      KazumiDialog.showToast(
        message: '这条没有 Bangumi ID，先用「重新映射到番剧」绑一部',
      );
      return;
    }
    setState(() => _refreshingInfo = true);
    final detail = await BangumiApi.getBangumiInfoByID(entry.bangumiId);
    if (!mounted) return;
    if (detail == null) {
      setState(() => _refreshingInfo = false);
      KazumiDialog.showToast(message: '拉取失败，请检查网络后重试');
      return;
    }
    final saved = await LibraryStore.instance.remapAnime(entry.key, detail);
    if (!mounted) return;
    setState(() => _refreshingInfo = false);
    if (saved == null) {
      KazumiDialog.showToast(message: '更新失败，这条档案已经不在了');
      return;
    }
    KazumiDialog.showToast(message: '重新获取成功');
  }

  BangumiItem _toBangumiItem(AnimeEntry entry) {
    final votesCount = List<int>.of(entry.votesCount);
    while (votesCount.length < 10) {
      votesCount.add(0);
    }
    final cover = entry.coverUrl;
    final name = entry.titleOriginal.trim().isEmpty
        ? entry.titleCn
        : entry.titleOriginal;
    return BangumiItem(
      id: entry.bangumiId,
      type: 2,
      name: name,
      nameCn: entry.titleCn,
      summary: entry.summary,
      airDate: entry.airDate,
      airWeekday: entry.airWeekday,
      rank: entry.rank,
      images: {
        'large': cover,
        'common': cover,
        'medium': cover,
        'small': cover,
        'grid': cover,
      },
      tags: [
        for (final tag in entry.tags)
          BangumiTag(name: tag, count: 0, totalCount: 0),
      ],
      alias: List<String>.of(entry.aliases),
      ratingScore: entry.score,
      votes: entry.votes,
      votesCount: votesCount,
      info: entry.info,
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    if (entry == null) {
      return Scaffold(
        appBar: const SysAppBar(title: Text('番剧详情')),
        body: const Center(child: Text('这条档案已经不在了')),
      );
    }
    return Scaffold(
      appBar: SysAppBar(
        backgroundColor: Colors.transparent,
        title: Text(entry.displayTitle, overflow: TextOverflow.ellipsis),
        // 删除 / 跳转 / 重新映射 / 重新获取统一收进三点菜单，和安卓端一致。
        actions: [
          KazumiMoreButton(
            tooltip: '更多操作',
            // AppBar 的 actions 槽位高 48，热区跟着放到 48。
            size: 48,
            menuChildren: [
              KazumiMenuItem(
                label: '跳转到 Bangumi 详情页',
                leadingIcon: const Icon(Icons.open_in_new_rounded, size: 18),
                onPressed: entry.bangumiId > 0 ? _openBangumiInfo : null,
              ),
              KazumiMenuItem(
                label: '重新映射到番剧',
                leadingIcon: const Icon(Icons.sync_alt, size: 18),
                onPressed: _remapAnime,
              ),
              KazumiMenuItem(
                label: '重新获取番剧信息',
                leadingIcon: const Icon(Icons.refresh, size: 18),
                onPressed: _refreshInfo,
              ),
              KazumiMenuItem(
                label: '添加到计划',
                leadingIcon: const Icon(Icons.playlist_add_rounded, size: 18),
                onPressed: () => showAddToPlanDialog(context, entry.key),
              ),
              const KazumiMenuDivider(),
              KazumiMenuItem(
                label: '删除这条档案',
                leadingIcon: const Icon(Icons.delete_outline, size: 18),
                destructive: true,
                onPressed: _delete,
              ),
            ],
          ),
        ],
      ),
      body: Stack(
        children: [
          // 整页沉浸背景（2026-12-05 用户要求照搬 Kazumi 手机版那套）：
          // 模糊封面铺满整个页面，内容浮在上面。原来只铺顶上 320 高的一条带子，
          // 往下翻一屏就是干底；现在整页都是同一张图。
          // 顶部压一层页面底色，从顶栏底下自然化进来，不出现硬边。
          Positioned.fill(
            child: IgnorePointer(
              child: HeaderBlurBackground(
                imageUrl: entry.coverUrl,
                opacity: 0.32,
                fadeStart: 0.6,
                bottomFeatherHeight: 72,
                topScrimHeight: kToolbarHeight + 96,
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 840;
              final left = _LeftPane(entry: entry);
              final right = _RightPane(
                entry: entry,
                status: _status,
                startDate: _startDate,
                finishDate: _finishDate,
                startApproxLabel: _approxYear > 0
                    ? AnimeEntry.approxLabelFor(
                        _approxYear,
                        _approxMonth,
                        _approxDay,
                      )
                    : null,
                finishApproxLabel: _finishApproxYear > 0
                    ? AnimeEntry.approxLabelFor(
                        _finishApproxYear,
                        _finishApproxMonth,
                        _finishApproxDay,
                      )
                    : null,
                ratingController: _rating,
                onRatingChanged: (_) => _markTyping(),
                ratingFocus: _ratingFocus,
                personalTags: _personalTags,
                onAddTag: _addPersonalTag,
                onRemoveTag: _removePersonalTag,
                onStatus: (status) {
                  setState(() {
                    _status = status;
                    final dates = autoFillDatesOnStatusChange(
                      startDate: _startDate,
                      finishDate: _finishDate,
                      startApprox: _approxYear > 0,
                      finishApprox: _finishApproxYear > 0,
                      next: status,
                    );
                    _startDate = dates.startDate;
                    _finishDate = dates.finishDate;
                  });
                  _persist();
                },
                onPickStart: () => _pickDate(start: true),
                onPickFinish: () => _pickDate(start: false),
                onClearStart: _clearStartDate,
                onClearFinish: _clearFinishDate,
                reviews: _reviews,
                reviewsExpanded: _reviewsExpanded,
                onToggleExpanded: () =>
                    setState(() => _reviewsExpanded = !_reviewsExpanded),
                onAddReview: _addReview,
                onDeleteReview: _deleteReview,
                onEditReview: _markTyping,
                pendingDeletion: _pendingDeletion,
                onUndoDelete: _undoDelete,
                diaries: LibraryStore.instance.diariesOf(entry.key),
                onAddDiary: _addDiary,
              );
              if (!wide) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [left, const SizedBox(height: 16), right],
                  ),
                );
              }
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 340, child: left),
                    const SizedBox(width: 20),
                    Expanded(child: right),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LeftPane extends StatelessWidget {
  const _LeftPane({required this.entry});

  final AnimeEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: entry.coverSource.isEmpty
                ? Container(
                    color: theme.colorScheme.surfaceContainerHighest,
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.image_not_supported_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                : EntryCover(
                    url: entry.coverSource,
                    emptyIconSize: 32,
                    placeholderColor: theme.colorScheme.surfaceContainerHighest,
                  ),
          ),
        ),
        const SizedBox(height: 14),
        Text(entry.displayTitle, style: theme.textTheme.titleLarge),
        if (entry.subtitle.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            entry.subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _InfoChip(icon: Icons.event_outlined, text: entry.airQuarterLabel),
            if (entry.score > 0)
              _InfoChip(
                icon: Icons.star_outline,
                text: '${entry.score.toStringAsFixed(1)} 分',
              ),
            if (entry.rank > 0)
              _InfoChip(
                icon: Icons.leaderboard_outlined,
                text: 'Rank ${entry.rank}',
              ),
          ],
        ),
        if (entry.tags.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('标签', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in entry.tags.take(16))
                Chip(
                  label: Text(tag),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
            ],
          ),
        ],
        // 简介放在左列最下方，超 7 行截断并可展开。
        if (entry.summary.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          TonalCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('简介', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                _ExpandableSummary(text: entry.summary),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text(text, style: theme.textTheme.labelMedium),
        ],
      ),
    );
  }
}

/// 状态图标：与顶部收藏按钮的图标保持一致。
IconData _statusIcon(AnimeStatus status) => switch (status) {
      AnimeStatus.watching => Icons.play_circle_outline,
      AnimeStatus.wantToWatch => Icons.star_rounded,
      AnimeStatus.watched => Icons.done,
      AnimeStatus.paused => Icons.pause_circle_outline,
      AnimeStatus.dropped => Icons.block,
    };

/// 状态胶囊：图标 + 文字，点开下拉菜单换状态。
class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.selected,
    required this.icon,
    this.onTap,
  });

  final String label;
  final bool selected;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground =
        selected ? colors.onPrimaryContainer : colors.onSurfaceVariant;
    return Material(
      color: selected ? colors.primaryContainer : colors.surfaceContainerHighest,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      animationDuration: const Duration(milliseconds: 200),
      child: InkWell(
        onTap: onTap,
        // 默认水波太抢眼，压到 barely-visible 的一层。
        splashColor: foreground.withValues(
          alpha: ClickFeedback.splashOnTintedAlpha,
        ),
        highlightColor: foreground.withValues(
          alpha: ClickFeedback.highlightOnTintedAlpha,
        ),
        hoverColor: foreground.withValues(
          alpha: ClickFeedback.hoverOnTintedAlpha,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: 6),
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: foreground,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 简介：超过 7 行折叠，右下角「展开 / 收起」。
class _ExpandableSummary extends StatefulWidget {
  const _ExpandableSummary({required this.text});

  final String text;

  @override
  State<_ExpandableSummary> createState() => _ExpandableSummaryState();
}

class _ExpandableSummaryState extends State<_ExpandableSummary> {
  static const int _maxLines = 7;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final lineCount = painter.computeLineMetrics().length;
        painter.dispose();
        final truncatable = lineCount > _maxLines;
        final collapsed = truncatable && !_expanded;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.text,
              style: style,
              maxLines: collapsed ? _maxLines : null,
              overflow: collapsed ? TextOverflow.ellipsis : null,
            ),
            if (truncatable)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(_expanded ? '收起' : '展开'),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _RightPane extends StatelessWidget {
  const _RightPane({
    required this.entry,
    required this.status,
    required this.startDate,
    required this.finishDate,
    required this.startApproxLabel,
    required this.finishApproxLabel,
    required this.ratingController,
    required this.ratingFocus,
    required this.onRatingChanged,
    required this.personalTags,
    required this.onAddTag,
    required this.onRemoveTag,
    required this.onStatus,
    required this.onPickStart,
    required this.onPickFinish,
    required this.onClearStart,
    required this.onClearFinish,
    required this.reviews,
    required this.reviewsExpanded,
    required this.onToggleExpanded,
    required this.onAddReview,
    required this.onDeleteReview,
    required this.onEditReview,
    required this.pendingDeletion,
    required this.onUndoDelete,
    required this.diaries,
    required this.onAddDiary,
  });

  final AnimeEntry entry;
  final AnimeStatus status;
  final String startDate;
  final String finishDate;

  /// 非 null 表示这一项用的是模糊日期，直接显示这句文案。
  final String? startApproxLabel;
  final String? finishApproxLabel;
  final TextEditingController ratingController;
  final FocusNode ratingFocus;
  final ValueChanged<String> onRatingChanged;
  final List<String> personalTags;
  final VoidCallback onAddTag;
  final ValueChanged<String> onRemoveTag;
  final ValueChanged<AnimeStatus> onStatus;
  final VoidCallback onPickStart;
  final VoidCallback onPickFinish;
  final VoidCallback onClearStart;
  final VoidCallback onClearFinish;
  final List<_ReviewDraft> reviews;
  final bool reviewsExpanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onAddReview;
  final ValueChanged<_ReviewDraft> onDeleteReview;
  final VoidCallback onEditReview;
  final _PendingDeletion? pendingDeletion;
  final VoidCallback onUndoDelete;
  final List<DiaryEntry> diaries;
  final VoidCallback onAddDiary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TonalCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('我的记录', style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              // 状态胶囊与「个人评分」同一行：胶囊在左，评分整体靠右，
              // 输入框按「0.0 ~ 10.0」收窄（原来 120 太宽），高度与胶囊齐平。
              // 菜单与顶部收藏按钮同一套（KazumiMenuButton + KazumiMenuItem）。
              Row(
                children: [
                  KazumiMenuButton(
                    builder: (context, toggle) => Tooltip(
                      message: '选择状态',
                      child: _StatusPill(
                        label: status.label,
                        selected: true,
                        icon: _statusIcon(status),
                        onTap: toggle,
                      ),
                    ),
                    menuChildren: [
                      for (final item in AnimeStatus.values)
                        KazumiMenuItem(
                          label: item.label,
                          leadingIcon: Icon(_statusIcon(item), size: 18),
                          selected: item == status,
                          onPressed: () => onStatus(item),
                        ),
                    ],
                  ),
                  const Spacer(),
                  Text('个人评分', style: theme.textTheme.labelLarge),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 72,
                    child: TextField(
                      controller: ratingController,
                      focusNode: ratingFocus,
                      // 只清自己。原来写的是 FocusScope.of(context).unfocus()，
                      // 会把整个焦点域一起清掉 —— 点简评气泡时，这一句可能
                      // 把气泡刚拿到的焦点也顶掉，表现就是「点气泡没反应」。
                      onTapOutside: (_) => ratingFocus.unfocus(),
                      onChanged: onRatingChanged,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        TextInputFormatter.withFunction((oldValue, newValue) {
                          if (newValue.text.isEmpty ||
                              RegExp(
                                r'^\d{0,2}(\.\d?)?$',
                              ).hasMatch(newValue.text)) {
                            return newValue;
                          }
                          return oldValue;
                        }),
                      ],
                      decoration: const InputDecoration(
                        isDense: true,
                        // 上下留白从 6 加到 9，框高约 40：之前 6 时字几乎顶到
                        // 上下边框，桌面端看着太矮。
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 9,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _DateField(
                      label: '开始看',
                      value: startDate,
                      approxText: startApproxLabel,
                      onPick: onPickStart,
                      onClear: onClearStart,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _DateField(
                      label: '看完',
                      value: finishDate,
                      approxText: finishApproxLabel,
                      onPick: onPickFinish,
                      onClear: onClearFinish,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text('标签', style: theme.textTheme.labelLarge),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: onAddTag,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('添加标签'),
                  ),
                ],
              ),
              if (personalTags.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in personalTags)
                      InputChip(
                        label: Text(tag),
                        onDeleted: () => onRemoveTag(tag),
                        deleteIcon: const Icon(Icons.close, size: 14),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                  ],
                ),
              const SizedBox(height: 8),
              Text('简评', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              _ReviewBubbles(
                reviews: reviews,
                expanded: reviewsExpanded,
                onToggleExpanded: onToggleExpanded,
                onAdd: onAddReview,
                onDelete: onDeleteReview,
                onEdit: onEditReview,
              ),
            ],
          ),
        ),
        if (pendingDeletion != null) ...[
          const SizedBox(height: 12),
          _UndoBar(
            text: '已删除「${_previewText(pendingDeletion!.draft.text)}」',
            onUndo: onUndoDelete,
          ),
        ],
        const SizedBox(height: 16),
        TonalCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('相关日记', style: theme.textTheme.titleMedium),
                  ),
                  TextButton.icon(
                    onPressed: onAddDiary,
                    icon: const Icon(Icons.edit_note),
                    label: const Text('写一篇'),
                  ),
                ],
              ),
              if (diaries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '还没有为这部番写过日记。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final diary in diaries) _DiaryRow(diary: diary),
            ],
          ),
        ),
      ],
    );
  }

  static String _previewText(String text) {
    final flat = text.replaceAll('\n', ' ').trim();
    if (flat.isEmpty) return '空简评';
    return flat.length <= 12 ? flat : '${flat.substring(0, 12)}…';
  }
}

/// 简评气泡列表：新 → 旧，超过 3 条默认只显示最新两条。
class _ReviewBubbles extends StatelessWidget {
  const _ReviewBubbles({
    required this.reviews,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onAdd,
    required this.onDelete,
    required this.onEdit,
  });

  final List<_ReviewDraft> reviews;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onAdd;
  final ValueChanged<_ReviewDraft> onDelete;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final collapsible = reviews.length > 3;
    final visible = collapsible && !expanded
        ? reviews.take(2).toList()
        : reviews;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final draft in visible) ...[
          _ReviewBubbleTile(
            key: ValueKey(draft.id),
            draft: draft,
            onDelete: () => onDelete(draft),
            onEdit: onEdit,
          ),
          const SizedBox(height: 10),
        ],
        if (collapsible)
          Align(
            alignment: Alignment.center,
            child: TextButton(
              onPressed: onToggleExpanded,
              child: Text(expanded ? '收起 ↑' : '展开 ↓'),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: _AddBubbleButton(onPressed: onAdd),
        ),
      ],
    );
  }
}

class _ReviewBubbleTile extends StatelessWidget {
  const _ReviewBubbleTile({
    super.key,
    required this.draft,
    required this.onDelete,
    required this.onEdit,
  });

  final _ReviewDraft draft;
  final VoidCallback onDelete;
  final VoidCallback onEdit;

  /// 把光标放到文本末尾并聚焦。
  ///
  /// 只有「修改」会进来：那是点菜单触发的，TextField 自己收不到 tap，
  /// 不会设置选区，所以这里主动把光标挪到末尾。
  void _focusField() {
    final node = draft.focusNode;
    if (node.context == null) return;
    draft.controller.selection = TextSelection.collapsed(
      offset: draft.controller.text.length,
    );
    node.requestFocus();
  }

  /// 「修改」：切成输入框、光标落到末尾并聚焦。
  ///
  /// 等菜单关完再抢焦点 —— 菜单收起时会把焦点还给触发它的那个按钮，
  /// 同步 requestFocus 会被它顶掉。`MenuAnchor` 下关闭通常在同一帧完成，
  /// 但各平台恢复焦点的时机不完全一致，postFrame 更稳。
  void _beginEdit() {
    draft.editing.value = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 气泡可能已被移出列表（controller 随之 dispose），先看它还在不在。
      _focusField();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.bodyMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              draft.date,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            // 项目规范里三点菜单一律走 KazumiMoreButton（禁止直接用
            // PopupMenuButton）。size 默认 40、自带最小 48 点击区，行内用
            // 28，否则这一行会白撑高一截、和下面气泡之间空出很大一块。
            KazumiMoreButton(
              size: 28,
              iconSize: 18,
              menuChildren: [
                KazumiMenuItem(
                  label: '修改',
                  leadingIcon: const Icon(Icons.edit_outlined, size: 16),
                  onPressed: _beginEdit,
                ),
                KazumiMenuItem(
                  label: '删除',
                  leadingIcon: const Icon(Icons.delete_outline, size: 16),
                  destructive: true,
                  onPressed: onDelete,
                ),
              ],
            ),
          ],
        ),
        // 气泡平时是只读文本：要改只能走右上角三点的「修改」，或刚点加号
        // 新增时自动进输入态。点气泡本身**不做任何事** —— 这是需求定的入口，
        // 别在外面再包一层可点击的 GestureDetector。
        Container(
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: ValueListenableBuilder<bool>(
            valueListenable: draft.editing,
            builder: (context, editing, _) {
              if (!editing) {
                final empty = draft.controller.text.isEmpty;
                return Text(
                  empty ? '写点什么…' : draft.controller.text,
                  style: empty
                      ? style?.copyWith(color: colors.onSurfaceVariant)
                      : style,
                );
              }
              return TextField(
                controller: draft.controller,
                focusNode: draft.focusNode,
                autofocus: true,
                onChanged: (_) => onEdit(),
                // 点到气泡以外的任何地方都失焦；失焦会走 _ReviewDraft 的
                // onBlur → 退出输入态 + 自动保存。移动端默认不这么做，必须显式写。
                onTapOutside: (_) => draft.focusNode.unfocus(),
                minLines: 1,
                maxLines: null,
                style: style,
                // `isCollapsed` 而不是 `isDense`：isDense 仍留 8dp 上下内边距，
                // 气泡一进输入态就长高 8dp、文字整体往下坠（用户 2026-12-03 报的
                // 「编辑简评气泡时大小也保持不变」）。isCollapsed 把 contentPadding
                // 收成 0，量出来和只读那行 Text 一样高，切进切出气泡纹丝不动。
                decoration: InputDecoration(
                  isCollapsed: true,
                  hintText: '写点什么…',
                  hintStyle: style?.copyWith(color: colors.onSurfaceVariant),
                  border: InputBorder.none,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 虚线小方块 + 号，用自绘边框还原示意图里的「新增气泡」。
class _AddBubbleButton extends StatelessWidget {
  const _AddBubbleButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: '新增简评',
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: CustomPaint(
          painter: _DashedBorderPainter(color: colors.outline, radius: 8),
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(Icons.add, size: 18, color: colors.primary),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dash = 4.0;
    const gap = 3.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

class _UndoBar extends StatelessWidget {
  const _UndoBar({required this.text, required this.onUndo});

  final String text;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextButton(onPressed: onUndo, child: const Text('撤销')),
          ],
        ),
      ),
    );
  }
}

/// 「记不清了？」里的单段数字输入框（年 / 月 / 日各一个）。
class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.maxLength,
    this.focusNode,
  });

  final TextEditingController controller;
  final String label;
  final int maxLength;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(maxLength),
      ],
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.value,
    required this.onPick,
    required this.onClear,
    this.approxText,
  });

  final String label;
  final String value;
  final VoidCallback onPick;

  final VoidCallback onClear;

  /// 非 null 表示这项是模糊日期，直接显示这句话。
  final String? approxText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dot = formatDotDate(value);
    final display = value.isEmpty ? '未填写' : (dot.isEmpty ? value : dot);
    return InkWell(
      onTap: onPick,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    approxText ?? display,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: approxText == null
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (value.isEmpty && approxText == null)
              Icon(
                Icons.calendar_today_outlined,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              )
            else
              IconButton(
                tooltip: '清空',
                visualDensity: VisualDensity.compact,
                onPressed: onClear,
                icon: const Icon(Icons.close, size: 16),
              ),
          ],
        ),
      ),
    );
  }
}

class _DiaryRow extends StatelessWidget {
  const _DiaryRow({required this.diary});

  final DiaryEntry diary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Icons.book_outlined,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      title: Text(
        diary.displayTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${diary.date}　${diary.excerpt}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => context.pushNamed('/diaryDetail/${diary.id}'),
    );
  }
}
