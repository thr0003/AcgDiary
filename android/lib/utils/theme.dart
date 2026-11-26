import 'package:flutter/material.dart';

ThemeData oledDarkTheme(ThemeData defaultDarkTheme) {
  return defaultDarkTheme.copyWith(
    scaffoldBackgroundColor: Colors.black,
    colorScheme: defaultDarkTheme.colorScheme.copyWith(
      onPrimary: Colors.black,
      onSecondary: Colors.black,
      surface: Colors.black,
      onSurface: Colors.white,
    ),
  );
}

/// 统一的点击反馈外观。
///
/// Material 的水波 / 悬停高亮默认画成方角（自定义 child 的 `PopupMenuButton`
/// 最明显），这里把内置按钮与菜单的形状统一成圆角矩形，水波跟着裁圆，
/// 不会再出现一块突兀的方形高亮。
///
/// 新写的可点控件请自己给 `InkWell` 传 `borderRadius`；`PopupMenuButton` 的自定义
/// child 记得传 `borderRadius: BorderRadius.circular(kTapFeedbackRadius)`。
const double kTapFeedbackRadius = 10;

ThemeData applyRoundedTapFeedback(ThemeData theme) {
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(kTapFeedbackRadius),
  );
  final menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );
  return theme.copyWith(
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(shape: WidgetStatePropertyAll(buttonShape)),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(shape: WidgetStatePropertyAll(buttonShape)),
    ),
    popupMenuTheme: PopupMenuThemeData(shape: menuShape),
    menuTheme: MenuThemeData(
      style: MenuStyle(shape: WidgetStatePropertyAll(menuShape)),
    ),
  );
}

/// 点击反馈（水波 / 按住 / 悬停）的统一口径，两端逐字一致。
///
/// 为什么必须显式写 `splashFactory`：`ThemeData` 按平台给默认值
/// （`useInkSparkle = platform == TargetPlatform.android`）——安卓是
/// [InkSparkle]（触点炸一小簇星火，淡底上几乎看不出来），桌面 / iOS 是
/// [InkRipple]（经典向外扩散的圆环）。同一段 `InkWell` 代码在两端手感不同，
/// 只因这个默认值，跟控件自己写的颜色无关（会话 CE）。
///
/// 新写的可点控件请从这里取透明度和时长，不要再手抄 0.10 / 0.06 这种数字。
class ClickFeedback {
  /// 水波工厂：两端一律用扩散圆环，不用 InkSparkle。
  static const InteractiveInkFeatureFactory splashFactory =
      InkRipple.splashFactory;

  /// 水波 / 按住 / 悬停的透明度，一律叠在 `onSurface` 上。
  static const double splashAlpha = 0.10;
  static const double highlightAlpha = 0.06;
  static const double hoverAlpha = 0.06;

  /// 有色底（工具栏药丸 / 圆钮，叠在 primaryContainer 上）用更淡的一档水波。
  static const double splashOnTintedAlpha = 0.06;
  static const double highlightOnTintedAlpha = 0.04;
  static const double hoverOnTintedAlpha = 0.04;

  /// 通用点击反馈时长；`Material.animationDuration` 默认就是这个值。
  static const Duration duration = Duration(milliseconds: 200);

  /// 卡片的「按住整卡提亮」：比通用更短，点下去立刻看得见，不等水波铺开。
  static const Duration cardDuration = Duration(milliseconds: 160);
  static const double cardBaseAlpha = 0.07;
  static const double cardPressedAlpha = 0.13;
}
