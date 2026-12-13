# 看番日记 · AcgDiary

> 内测版 · Windows `1.0.0-alpha+2` / Android `1.0.0+2`

一个纯本地的番剧资料库与日记本：把看过的番、进度和当下的心情写进自己的日记，不需要任何在线账号。番剧元数据取自 [Bangumi 番组计划](https://bgm.tv)，而条目内容（状态、评分、短评、长评、截图、回忆）全部保存在本机。

本项目由 [Kazumi](https://github.com/Predidit/Kazumi) 2.4.6 改造而来，去掉了播放器、弹幕、下载与视频源，只保留「看番记录 + 资料库 + 日记」。仓库同时收纳 Windows 与 Android 两个 Flutter 工程，两者各自维护 `lib/`。

## 功能

**数据库**

- 五档状态：在看 / 想看 / 看过 / 搁置 / 抛弃
- 三种视图：封面墙、列表、详细信息表
- 封面墙固定 158 : 245 比例、整行等高，标题两行截断；工具栏支持搜索、标签筛选（可切「全部满足 / 任一满足」）、排序与升降序
- 详情页：评分、客观与主观标签、别名、开始 / 看完日期（支持只记大概年份的模糊日期）、回忆短评、长评、自定义排序值

**日记与计划**

- 日记：按日期记录观看心情，可挂截图
- 计划表：追番计划与进度
- 时间表：按季度浏览当季新番

**小组件**

- 年鉴（按月 / 按年浏览）、奖项海报（可导出成图）、分级榜单、定时提醒、最佳盘点

**数据**

- 全量 JSON 备份与恢复，数据库 / 计划表 xlsx、日记 docx 导出，图片可随数据打包成 zip
- WebDAV 同步：文本增量 + 图片增量；两台设备都改过时，可选以本机或云端为准
- 主题：跟随系统 / 亮 / 暗、OLED 纯黑，主题色可换

## 技术栈

- Flutter（Windows 桌面 + Android）
- 本地存储：Hive（`.g.dart` 手写维护，不使用 build_runner）
- 番剧元数据：Bangumi API
- 同步：WebDAV

## 目录结构

```text
AcgDiary/
├─ windows/   Windows 版 Flutter 工程
└─ android/   Android 版 Flutter 工程
```

功能与界面以 Windows 版为准，Android 版按平台做适配，两个 `lib/` 允许存在差异。

## 构建

要求 Flutter ≥ 3.50.1、Dart ≥ 3.10。

Windows（需 Visual Studio 2022 的「使用 C++ 的桌面开发」工作负载）：

```bash
cd windows
flutter pub get
flutter build windows --release
```

产物位于 `windows/build/windows/x64/runner/Release/`。

Android（需 Android SDK 与 JDK 17 以上）：

```bash
cd android
flutter pub get
flutter build apk --release
```

产物位于 `android/build/app/outputs/flutter-apk/app-release.apk`。

> 构建链对上游做过局部补丁：`ech_http` 会把根证书整段塞进一个 C++ 字符串字面量，超过 MSVC 16380 字节上限，导致 Windows 构建报 `C2026` 失败。`tools/patch_ech_http_ca_bundle.py` 会把证书拆段。该补丁针对固定的依赖版本，请勿随意 `pub upgrade`。

## 许可与致谢

本项目基于 [Kazumi](https://github.com/Predidit/Kazumi) 修改，遵循 GNU 通用公共许可证第 3 版（GPL-3.0）授权，保留原作者版权与致谢。上游项目内嵌的字体、图标等美术资源版权归各自权利人所有。番剧元数据来自 [Bangumi 番组计划](https://bgm.tv)。

本软件按「现状」提供，不对适用性、可靠性或准确性作任何明示或暗示的担保；在法律允许的最大范围内，作者与贡献者不承担任何因使用本软件而产生的损害赔偿责任。本项目不收集任何用户数据，不含遥测组件。
