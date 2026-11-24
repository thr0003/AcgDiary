import 'dart:convert';
import 'dart:io';

import 'package:hive_ce/hive.dart';
import 'package:acg_diary/hive_registrar.g.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/collect/collect_module.dart';
import 'package:acg_diary/modules/entry/anime_entry.dart';

void main() async {
  final dir = r'D:\bin\2026-11-23\hive-copy';
  Hive.init(dir);
  Hive.registerAdapters();

  final out = <String, dynamic>{};

  final fav = await Hive.openBox<BangumiItem>('favorites');
  out['favorites'] = fav.values
      .map((b) => {
            'id': b.id,
            'name': b.name,
            'nameCn': b.nameCn,
            'airDate': b.airDate,
            'alias': b.alias,
          })
      .toList();

  final col = await Hive.openBox<CollectedBangumi>('collectibles');
  out['collectibles'] = col.values
      .map((c) => {
            'id': c.bangumiItem.id,
            'name': c.bangumiItem.name,
            'nameCn': c.bangumiItem.nameCn,
            'airDate': c.bangumiItem.airDate,
            'alias': c.bangumiItem.alias,
            'type': c.type,
          })
      .toList();

  final anime = await Hive.openBox<AnimeEntry>('kf_anime_entries');
  out['anime'] = anime.values
      .map((a) => {
            'bangumiId': a.bangumiId,
            'titleCn': a.titleCn,
            'titleOriginal': a.titleOriginal,
          })
      .toList();

  final file = File(r'D:\bin\2026-11-23\hive-dump.json');
  await file.writeAsString(jsonEncode(out));
  print('favorites=${out['favorites'].length} collectibles=${out['collectibles'].length} anime=${out['anime'].length}');
  await Hive.close();
}
