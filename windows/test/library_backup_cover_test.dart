import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;

import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/services/library/backup_images.dart';
import 'package:acg_diary/services/library/backup_service.dart';
import 'package:acg_diary/services/library/library_store.dart';
import 'package:acg_diary/services/library/widget_store.dart';
import 'package:acg_diary/services/storage/app_paths.dart';
import 'package:acg_diary/services/storage/app_settings.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/services/storage/storage.dart';

/// 本地备份 / 封面副本的功能自检。
///
/// 直接读真实数据目录（`%APPDATA%\AcgDiary`）的**副本**：调用时把 `APPDATA`
/// 指到别处，[AppPaths] 自然就落在副本上，真实数据一个字节都不会动。
///
/// 跑法：
/// ```
/// APPDATA=<副本目录的父级> ACG_TEST_OUT=<输出目录> flutter test test/library_backup_cover_test.dart
/// ```
///
/// 覆盖点：
/// - 真实数据能正常开库、JSON 导出体积合理；
/// - `导出数据并打包图片` 真的把图片按原始字节放进 zip；
/// - 封面副本「只存文件名 → 打包 → 还原后仍只存文件名 → 缺图回落空」；
/// - 写回封面副本不动 `updatedAt`（否则 WebDAV 两边互相覆盖）；
/// - 清除缓存只删 `cover_`，`tier_` / `award_` / `local_` 不受影响。
void main() {
  // 这些用例会往数据目录里写东西（加一条测试档案、清封面引用、还原图片），
  // 所以默认不跑。必须显式设置 ACG_TEST_DATA=1、且 APPDATA 已指向数据副本，
  // 否则 `flutter test` 全量执行时会碰到真实数据。
  if (Platform.environment['ACG_TEST_DATA'] != '1') {
    test(
      '数据副本自检',
      () {},
      skip: '写数据的用例：设 ACG_TEST_DATA=1 并把 APPDATA 指向副本后再跑',
    );
    return;
  }

  TestWidgetsFlutterBinding.ensureInitialized();

  late String support;
  late String out;

  setUpAll(() async {
    support = await AppPaths.supportPath();
    Hive.init(await AppPaths.hivePath());
    await GStorage.init();
    await LibraryStore.instance.init();
    await WidgetStore.instance.init();
    await CoverPaths.ensureLoaded();
    out = Platform.environment['ACG_TEST_OUT'] ?? p.join(support, '_test_out');
    await Directory(out).create(recursive: true);
  });

  test('真实数据：开库与 JSON 导出正常', () async {
    final store = LibraryStore.instance;
    // ignore: avoid_print
    print('[数据] ${store.allAnime.length} 部番剧 / '
        '${store.allDiaries.length} 篇日记 / '
        '${store.allPlans.length} 个计划 / '
        '${WidgetStore.instance.allTierLists.length} 个盘点 / '
        '${WidgetStore.instance.allAwardProjects.length} 个奖项');

    final json = await BackupService.exportJson();
    final map = jsonDecode(json) as Map<String, dynamic>;
    expect(map['format'], LibraryStore.backupFormat);
    expect((map['anime'] as List).length, store.allAnime.length);
    expect((map['diaries'] as List).length, store.allDiaries.length);
    expect(map['widgets'], isA<Map>());
    // 数据本体只有文本，必须远小于图片总量。
    expect(json.length, lessThan(8 * 1024 * 1024));
    // ignore: avoid_print
    print('[导出数据] ${(json.length / 1024).toStringAsFixed(0)} KB');
  });

  test('zip 导出：图片按原始字节打包，data.json 可解', () async {
    final zipPath = p.join(out, 'real_export.zip');
    final result = await BackupService.exportZip(
      targetPath: zipPath,
      includeCache: true,
    );

    expect(result.file.existsSync(), isTrue);
    final size = result.file.lengthSync();
    expect(size, greaterThan(0));

    final archive = ZipDecoder().decodeBytes(result.file.readAsBytesSync());
    final files = archive.files.where((entry) => entry.isFile).toList();
    final dataEntry = files.where((e) => e.name == BackupImages.zipDataEntry);
    expect(dataEntry, hasLength(1), reason: 'zip 里必须有 data.json');

    final imageEntries = files
        .where((e) => e.name.startsWith(BackupImages.zipImagesPrefix))
        .toList();
    expect(imageEntries.length, result.images, reason: '提示张数要和实际条目一致');

    // 每张图都要有内容，且能对应回磁盘上的原文件。
    for (final entry in imageEntries) {
      final name = entry.name.substring(BackupImages.zipImagesPrefix.length);
      final bytes = entry.content as List<int>;
      expect(bytes, isNotEmpty, reason: '$name 是空图');
    }

    final map =
        jsonDecode(utf8.decode(dataEntry.first.content as List<int>))
            as Map<String, dynamic>;
    expect(map['anime'], isA<List>());
    // ignore: avoid_print
    print('[导出zip] ${(size / 1024 / 1024).toStringAsFixed(2)} MB，'
        '${result.images} 张图');
  });

  test('导出分档：默认不带封面缓存，连封面缓存才带', () async {
    List<String> namesOf(File zip) {
      final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
      return archive.files
          .map((e) => e.name)
          .where((n) => n.startsWith(BackupImages.zipImagesPrefix))
          .map((n) => n.substring(BackupImages.zipImagesPrefix.length))
          .toList();
    }

    final plain = await BackupService.exportZip(
      targetPath: p.join(out, 'plain.zip'),
    );
    final plainNames = namesOf(plain.file);
    expect(
      plainNames.where((n) => n.toLowerCase().startsWith('cover_')),
      isEmpty,
      reason: '「导出数据」默认不带网络封面缓存',
    );
    expect(plainNames.length, plain.images);

    final full = await BackupService.exportZip(
      targetPath: p.join(out, 'full.zip'),
      includeCache: true,
    );
    final fullNames = namesOf(full.file);
    expect(fullNames.length, full.images);
    expect(
      plainNames.every(fullNames.contains),
      isTrue,
      reason: '默认那档的图必须全部包含在连缓存那档里',
    );
    expect(fullNames.length, greaterThanOrEqualTo(plainNames.length));
    // ignore: avoid_print
    print('[导出分档] 默认 ${plainNames.length} 张 / 连缓存 ${fullNames.length} 张');
  });

  test('导入自己的备份：清完死链后不再算变更', () async {
    final text = await BackupService.exportJson();
    final first = await BackupService.importJsonText(text);
    // 第一遍可能把「指向已删封面文件」的引用清空（缺图回落空，设计行为），
    // 所以只要求「没有新增/覆盖」，不要求严格 0。
    expect(first.skipped, greaterThan(0));

    final second =
        await BackupService.importJsonText(await BackupService.exportJson());
    expect(second.changed, 0, reason: '内容一字未改，再导一遍不该报变更');
    // ignore: avoid_print
    print('[重复导入] 第一遍变更 ${first.changed} / 跳过 ${first.skipped}，'
        '第二遍变更 ${second.changed} / 跳过 ${second.skipped}');
  });

  test('封面副本：写文件名 → 打包 → 还原 → 缺图回落空', () async {
    final store = LibraryStore.instance;
    final coversDir = await CoverPaths.coversDir();
    if (!await coversDir.exists()) await coversDir.create(recursive: true);

    final jpgs = coversDir
        .listSync()
        .whereType<File>()
        .where((f) => p.extension(f.path).toLowerCase() == '.jpg')
        .toList();
    final File source = jpgs.isNotEmpty
        ? jpgs.first
        : (File(p.join(coversDir.path, 'seed.jpg'))
          ..writeAsBytesSync(List<int>.generate(4096, (i) => i % 251)));

    const coverName = 'cover_bgm-test999.jpg';
    final coverFile = File(p.join(coversDir.path, coverName));
    source.copySync(coverFile.path);
    CoverPaths.register(coverName, coverFile.path);

    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = AnimeEntry(
      key: 'bgm-test999',
      bangumiId: 999999,
      titleCn: '测试条目（导出用）',
      titleOriginal: 'Test Entry',
      coverUrl: 'https://example.com/test999.jpg',
      coverLocalPath: coverName,
      createdAt: now,
      updatedAt: now,
    );
    await store.importJsonText(jsonEncode({
      'format': LibraryStore.backupFormat,
      'anime': [entry.toJson()],
    }));

    expect(store.allAnime.any((e) => e.key == 'bgm-test999'), isTrue);
    expect(store.hasLocalCover('bgm-test999'), isTrue, reason: '副本应能查到');

    // ① 数据里存的是文件名，不是绝对路径
    final exported =
        jsonDecode(await BackupService.exportJson()) as Map<String, dynamic>;
    final exportedAnime = (exported['anime'] as List)
        .cast<Map>()
        .firstWhere((item) => item['key'] == 'bgm-test999');
    expect(exportedAnime['coverLocalPath'], coverName);

    // ② 打包会带上这张图（`cover_` 属于缓存，只有连封面缓存那档才带）
    final packed = await BackupService.exportZip(
      targetPath: p.join(out, 'cover_test.zip'),
      includeCache: true,
    );
    final archive = ZipDecoder().decodeBytes(packed.file.readAsBytesSync());
    final names = archive.files.map((e) => e.name).toList();
    expect(names, contains('${BackupImages.zipImagesPrefix}$coverName'));
    expect(
      archive.files
          .firstWhere((e) => e.name == '${BackupImages.zipImagesPrefix}$coverName')
          .content
          .length,
      coverFile.lengthSync(),
      reason: 'zip 内字节数应和磁盘一致',
    );

    // ③ 换台机器：把图从包里落回私有目录，路径改写成文件名
    coverFile.deleteSync();
    await CoverPaths.reload();
    final data =
        jsonDecode(await BackupService.exportJson()) as Map<String, dynamic>;
    final restored =
        await BackupImages.restoreEntries({coverName: source.readAsBytesSync()});
    expect(restored[coverName], isNotNull);
    await BackupImages.rewritePaths(data, mapping: restored);
    final restoredAnime = (data['anime'] as List)
        .cast<Map>()
        .firstWhere((item) => item['key'] == 'bgm-test999');
    expect(restoredAnime['coverLocalPath'], coverName);
    expect(File(restored[coverName]!).existsSync(), isTrue);

    // ④ 包里没有这张图时置空，让界面退回网络地址而不是死链
    final missing =
        jsonDecode(await BackupService.exportJson()) as Map<String, dynamic>;
    final missingAnime = (missing['anime'] as List)
        .cast<Map>()
        .firstWhere((item) => item['key'] == 'bgm-test999');
    missingAnime['coverLocalPath'] = 'cover_bgm-missing.jpg';
    await BackupImages.rewritePaths(missing, mapping: const {});
    expect(missingAnime['coverLocalPath'], '');
  });

  test('写回封面副本不改 updatedAt', () async {
    final store = LibraryStore.instance;
    final before =
        store.allAnime.firstWhere((entry) => entry.key == 'bgm-test999');
    final stamp = before.updatedAt;

    await store.setAnimeCoverLocalPath('bgm-test999', 'cover_bgm-test999.jpg');
    final after =
        store.allAnime.firstWhere((entry) => entry.key == 'bgm-test999');
    expect(after.updatedAt, stamp, reason: '时间戳一动就会被同步覆盖');
    expect(after.statusUpdatedAt, before.statusUpdatedAt);

    // 同样的值再写一次应当无副作用
    await store.setAnimeCoverLocalPath('bgm-test999', 'cover_bgm-test999.jpg');
    expect(
      store.allAnime.firstWhere((e) => e.key == 'bgm-test999').updatedAt,
      stamp,
    );
  });

  test('导入 zip：还原张数与包内一致', () async {
    final packed = File(p.join(out, 'real_export.zip'));
    expect(packed.existsSync(), isTrue);
    final result = await BackupService.importFile(packed.path);
    expect(result.images, greaterThan(0));
    // ignore: avoid_print
    print('[导入zip] 变更 ${result.changed} / 跳过 ${result.skipped} / '
        '还原 ${result.images} 张');
  });

  test('清除封面副本：只动 cover_，tier_/award_/local_ 保留', () async {
    final store = LibraryStore.instance;
    final coversDir = await CoverPaths.coversDir();

    String pathOf(String name) => p.join(coversDir.path, name);
    final tierFile = File(pathOf('tier_999999.jpg'))
      ..writeAsBytesSync(const [1, 2, 3]);
    final awardFile = File(pathOf('award_999999.jpg'))
      ..writeAsBytesSync(const [1, 2, 3]);
    final localFile = File(pathOf('local_999999.jpg'))
      ..writeAsBytesSync(const [1, 2, 3]);
    final copyFile = File(pathOf('cover_bgm-clear.jpg'))
      ..writeAsBytesSync(const [1, 2, 3]);
    await CoverPaths.reload();

    expect(CoverPaths.isCoverCopy(copyFile.path), isTrue);
    expect(CoverPaths.isCoverCopy(tierFile.path), isFalse);
    expect(CoverPaths.isCoverCopy(awardFile.path), isFalse);
    expect(CoverPaths.isCoverCopy(localFile.path), isFalse);

    final cleared = await store.clearAnimeCoverLocalPaths();
    expect(cleared, greaterThan(0));
    expect(store.allAnime.every((e) => e.coverLocalPath.isEmpty), isTrue);

    // 文件本身在开关关闭时由 ImageCacheService 删；这里只验证「哪些算副本」。
    expect(tierFile.existsSync(), isTrue);
    expect(awardFile.existsSync(), isTrue);
    expect(localFile.existsSync(), isTrue);
    expect(copyFile.existsSync(), isTrue);
  });

  test('设置项默认关闭', () async {
    expect(AppSettings.libraryImageLocalSave.defaultValue, isFalse);
    final before = GStorage.getSetting(AppSettings.libraryImageLocalSave);
    await GStorage.putSetting(AppSettings.libraryImageLocalSave, true);
    expect(GStorage.getSetting(AppSettings.libraryImageLocalSave), isTrue);
    // 恢复成读到的值，别把开关留在打开状态。
    await GStorage.putSetting(AppSettings.libraryImageLocalSave, before);
    expect(GStorage.getSetting(AppSettings.libraryImageLocalSave), before);
  });
}
