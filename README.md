# AcgDiary / 看番日记

个人番剧资料库与独立日记本。由 Kazumi 2.4.6 改造而来，已去掉播放器、弹幕、下载与视频源，只保留「看番记录 + 资料库 + 日记」。

本仓库同时收纳 Windows 版与 Android 版两个 Flutter 工程，**与 Kazumi 上游仓库无 git 关联**。

## 目录结构

```text
AcgDiary/
├─ windows/    Windows 版 Flutter 工程（可运行，热重载用 run-windows.bat）
└─ android/    Android 版 Flutter 工程（可运行，热重载用 run-android.bat）
```

两个子工程各自有独立的 `lib/`，**允许有意分叉**：需求用 `；；；` 切两段时，后段只改 `android/lib`。

## 文档

给 AI 读的文档不在本仓库，在 `D:\project\AcgDiary tip\windows\`（按仓库相对路径镜像）：

- `docs\项目说明.md` —— 代码地图：界面元素 / 功能 → 文件与类
- `docs\开发日志.md` —— 事实第一来源，按会话记录「做了什么、什么状态」
- `docs\计划.md` —— 功能清单，标记已做 / 准备做 / 丢弃
- `docs\界面规范.md` —— 圆角、底色、按钮热区、动画的定稿规范
- `交接提示词.md` —— 换新对话时交给下一个 AI 的提示词
- `雏形规格.md` —— 开工前的规格（历史，冲突以开发日志为准）

## 环境

- Flutter 3.50.1：`D:\apps\flutter\bin\flutter.bat`
- Android SDK：`D:\apps\android\SDK`（已装 android-37）
- JDK：`D:\apps\android\Android Studio\jbr`（编译 Android 前必须设 `JAVA_HOME`）
- 数据目录（Windows 运行时）：`%APPDATA%\AcgDiary`

## 构建

```bash
# Windows
cd windows
"D:/apps/flutter/bin/flutter.bat" build windows --release

# Android
export JAVA_HOME="D:/apps/android/Android Studio/jbr"
export ANDROID_HOME="D:/apps/android/SDK"
cd android
"D:/apps/flutter/bin/flutter.bat" build apk --release
```

## 约定

- 应用名「看番日记」；Windows 包名 `acg_diary`，安卓包名 `com.acgdiary.app`。
- 版本号：Windows `1.0.0-alpha+1`、安卓 `1.0.0+1`，发版前再统一；**不擅自改应用名 / 版本号 / 图标**。
- 数据目录固定 `%APPDATA%\AcgDiary`，不读写旧 Kazumi 目录。
- 改完不编译：`flutter analyze lib` 0 error 即可，本地热重载看效果；release / APK 只在明确要求时出。
- 临时构建日志与中间产物统一放 `D:\bin\<日期>\`，不留在仓库里。
