# AcgDiary / 看番日记

个人番剧资料库与独立日记本。由 Kazumi 2.4.6 改造而来，已去掉播放器、弹幕、下载与视频源，只保留「看番记录 + 资料库 + 日记」。

本仓库同时收纳 Windows 版与 Android 版两个 Flutter 工程，**与 Kazumi 上游仓库无 git 关联**。

## 目录结构

```text
AcgDiary/
├─ windows/    Windows 版 Flutter 工程（已实现，当前唯一可运行版本）
└─ android/    Android 版 Flutter 工程（进行中，先完成 Android 壳再编译）
```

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

- 应用名「看番日记」，包名 `com.acgdiary.app`（Android）。
- 数据目录固定，不读写旧 Kazumi 目录。
- `交接提示词.md` / `开工提示词.md` 含本机凭据与路径，已在 `.gitignore` 中排除，不提交。
- 临时构建日志与中间产物统一放 `D:\bin\<日期>\`，不留在仓库里。
