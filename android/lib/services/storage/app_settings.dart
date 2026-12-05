import 'package:acg_diary/services/storage/settings_keys.dart';

/// 看番日记自己的设置项（与 Kazumi 原有设置共存于同一 settings box）。
class AppSettings {
  /// WebDAV 服务器地址（完整目录，如 https://dav.example.com/dav/）。
  static const webdavUrl = SettingKey<String>(
    'kf_webdav_url',
    '',
    group: SettingGroup.webdav,
  );

  static const webdavUsername = SettingKey<String>(
    'kf_webdav_username',
    '',
    group: SettingGroup.webdav,
  );

  static const webdavPassword = SettingKey<String>(
    'kf_webdav_password',
    '',
    group: SettingGroup.webdav,
  );

  /// 启动时自动拉取合并一次。
  ///
  /// **默认关闭**（2026-12-05 用户定）：每次冷启动都去连一次 WebDAV，
  /// 在坚果云这类有请求额度的服务上属于白耗配额 —— 尤其手机一天要冷启很多次。
  /// 需要的用户在设置里手动打开即可。
  static const webdavAutoSync = SettingKey<bool>(
    'kf_webdav_auto_sync',
    false,
    group: SettingGroup.webdav,
  );

  /// 上次同步成功时间（毫秒时间戳，0 = 从未同步）。
  static const webdavLastSyncAt = SettingKey<int>(
    'kf_webdav_last_sync_at',
    0,
    group: SettingGroup.webdav,
  );

  /// 上次被服务端限流的时间（毫秒时间戳，0 = 没被限过）。
  ///
  /// 冷却期内（30 分钟）同步**一个请求都不发**：限流是按最近一段时间的请求
  /// 数判的，越点窗口越往后推。清掉这个键就等于「我现在就想再试一次」。
  static const webdavBlockedAt = SettingKey<int>(
    'kf_webdav_blocked_at',
    0,
    group: SettingGroup.webdav,
  );

  /// 数据库封面是否在首次显示后复制一份到私有目录（默认关）。
  ///
  /// 关 = 只用临时缓存（可被「清除图片缓存」随时清掉）；
  /// 开 = 滚到的封面顺手存本地，之后离线也看得到，导出也能带上。
  static const libraryImageLocalSave = SettingKey<bool>(
    'kf_library_image_local_save',
    false,
    group: SettingGroup.misc,
  );

  /// 番剧页排序方式（[AnimeSort.name]）。
  static const animeSort = SettingKey<String>(
    'kf_anime_sort',
    'recentlyModified',
    group: SettingGroup.misc,
  );

  /// 番剧页排序方向：true = 升序（默认），false = 降序。
  static const animeSortAscending = SettingKey<bool>(
    'kf_anime_sort_ascending',
    true,
    group: SettingGroup.misc,
  );

  /// 番剧页视图（[AnimeView.name]）。
  static const animeView = SettingKey<String>(
    'kf_anime_view',
    'grid',
    group: SettingGroup.misc,
  );

  /// 详细信息视图里封面列是否显示。
  static const animeDetailShowCover = SettingKey<bool>(
    'kf_anime_detail_show_cover',
    true,
    group: SettingGroup.misc,
  );

  /// 详细信息视图显示哪些列：`quarter` / `start` / `finish` / `score` 逗号拼接。
  ///
  /// 空串表示还没设置过，由页面给默认值（放送 / 开始看 / 看完，评分列默认关）。
  /// 标题列固定显示，不参与开关。
  static const animeDetailColumns = SettingKey<String>(
    'kf_anime_detail_columns',
    '',
    group: SettingGroup.misc,
  );

  /// 计划表显示哪些列：`cover` / `air` / `tags` 逗号拼接。
  ///
  /// 空串表示还没设置过，由页面按平台给默认值（桌面三列全显，安卓不显示
  /// 标签）。番剧名这一列固定显示，不参与开关。
  static const planColumns = SettingKey<String>(
    'kf_plan_columns',
    '',
    group: SettingGroup.misc,
  );

  /// 计划表是否把现有顺序整体倒过来（只在展示层生效，不改计划里存的顺序）。
  static const planReversed = SettingKey<bool>(
    'kf_plan_reverse',
    false,
    group: SettingGroup.misc,
  );

  /// 日记排序：true = 按日期，false = 按修改时间。
  static const diarySortByDate = SettingKey<bool>(
    'kf_diary_sort_by_date',
    true,
    group: SettingGroup.misc,
  );

  /// 日记排序方向：true = 最新优先，false = 最早优先。
  static const diarySortNewest = SettingKey<bool>(
    'kf_diary_sort_newest',
    true,
    group: SettingGroup.misc,
  );

  /// 新集提醒开关（Windows 启动时检查）。
  static const newEpisodeReminder = SettingKey<bool>(
    'kf_new_episode_reminder',
    true,
    group: SettingGroup.misc,
  );

  /// 最近一次弹出新集提醒的日期（`yyyy-MM-dd`），避免同一天重复弹。
  static const newEpisodeReminderDate = SettingKey<String>(
    'kf_new_episode_reminder_date',
    '',
    group: SettingGroup.misc,
  );

  /// 开始看 / 看完的模糊日期已经拆分过一次了吗。
  ///
  /// 老版本一条「记不清了」会把同一个日期写进两个字段，拆分后要补一份到
  /// 看完那一组；迁移只跑一次，避免用户手动只留一边时又被迁回去。
  static const approxDatesSplitMigrated = SettingKey<bool>(
    'kf_approx_dates_split_migrated',
    false,
    group: SettingGroup.misc,
  );
}
