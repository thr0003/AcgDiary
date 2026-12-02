import 'package:flutter/material.dart';

import 'package:acg_diary/modules/entry/diary_entry.dart';
import 'package:acg_diary/pages/diary/diary_detail_page.dart';

/// 新建日记时的入参。
class DiaryEditorArgs {
  const DiaryEditorArgs({this.diary, this.date, this.animeKey});

  final DiaryEntry? diary;

  /// 新建时的默认日期（`yyyy-MM-dd`），为空取今天。
  final String? date;

  /// 新建时预先关联的番剧（从番剧详情页「写一篇」进入）。
  final String? animeKey;
}

/// `/diaryEditor/` 现在只是「直接进编辑态」的转发入口。
///
/// 2026-12-02 起日记只有一页（[DiaryDetailPage]）：查看与编辑是同一套排版的
/// 两个状态，已有日记不再跳到独立表单页。这个类保留是因为日记列表 FAB、番剧
/// 详情「写一篇」都按这个路由和 [DiaryEditorArgs] 进来。
class DiaryEditorPage extends StatelessWidget {
  const DiaryEditorPage({super.key, required this.args});

  final DiaryEditorArgs args;

  @override
  Widget build(BuildContext context) {
    return DiaryDetailPage(
      diaryId: args.diary?.id ?? '',
      draftDate: args.date,
      draftAnimeKey: args.animeKey,
      startEditing: true,
    );
  }
}
