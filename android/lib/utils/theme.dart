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
