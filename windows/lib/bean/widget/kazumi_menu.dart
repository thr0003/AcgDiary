import 'package:flutter/material.dart';
import 'package:acg_diary/utils/theme.dart';

typedef KazumiMenuBuilder =
    Widget Function(BuildContext context, VoidCallback? toggle);

/// 菜单面板圆角。M3 默认只有 4，跟界面里的卡片（16）/ 胶囊（12）完全不搭，
/// 所以全站统一收到 12。
const double kazumiMenuRadius = 12;

/// 菜单顶边与入口按钮底边之间的竖直间距。
///
/// `MenuAnchor` 的 `alignment` 取的是「按钮的哪个点作为菜单左上角起点」：
/// `topStart` / `topEnd` 取顶边，菜单会**盖住按钮**往下铺；`bottomStart` /
/// `bottomEnd` 取底边，菜单才真正落在按钮下方。所以默认值必须配
/// [kazumiMenuGap] 一起用，否则面板会紧贴按钮、看起来像同一条边。
const double kazumiMenuGap = 4;

/// 锚点（按钮）高度超过这个值时仍从**顶边**展开。
///
/// 档位行那种「整行色块当按钮」的锚点有 120 高，若从底边展开，菜单会离
/// 点击位置一百多像素，小屏还会立刻触发翻转。这类超高锚点保留顶边展开。
const double kazumiMenuTallAnchor = 48;

/// 菜单项最小尺寸：一行放得下「四个字 + 18 图标」。
const Size kazumiMenuItemMinSize = Size(144, 48);

/// 三点入口默认热区边长与图标尺寸。
const double kazumiMoreButtonSize = 40;
const double kazumiMoreIconSize = 20;

/// 三点入口的圆角（水波按这个圆角裁）。
const double kazumiMoreButtonRadius = 10;

const _menuItemStyle = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(kazumiMenuItemMinSize),
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
  alignment: AlignmentDirectional.centerStart,
  visualDensity: VisualDensity.standard,
);

/// 菜单面板的统一外观：圆角 12、surfaceContainerHigh 底、elevation 3，
/// 以及「顶边贴按钮底边」的默认对齐（`bottomStart`）。
///
/// 调用方传进来的 [MenuStyle] 优先，没写的字段由这里补 —— 所以要改用
/// `topStart`（超高锚点）时，调用方显式传 alignment 就能盖掉这条默认。
MenuStyle kazumiMenuStyle(BuildContext context) => MenuStyle(
      alignment: AlignmentDirectional.bottomStart,
      backgroundColor: WidgetStatePropertyAll(
        Theme.of(context).colorScheme.surfaceContainerHigh,
      ),
      elevation: const WidgetStatePropertyAll(3),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(kazumiMenuRadius)),
        ),
      ),
    );

class KazumiMenuButton extends StatelessWidget {
  const KazumiMenuButton({
    super.key,
    required this.builder,
    required this.menuChildren,
    this.controller,
    this.enabled = true,
    this.animated = true,
    this.crossAxisUnconstrained = true,
    this.onOpen,
    this.onClose,
    this.alignmentOffset = const Offset(0, kazumiMenuGap),
    this.style,
  });

  final KazumiMenuBuilder builder;
  final List<Widget> menuChildren;
  final MenuController? controller;
  final bool enabled;

  /// 开合动画：M3 默认（展开 500ms / 收起 150ms，淡入 + 高度展开）。
  /// 系统开了「减少动画」时自动降级成瞬时。只有确实要瞬时开合的菜单才传 false。
  final bool animated;
  final bool crossAxisUnconstrained;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  /// 菜单相对按钮的像素偏移，默认竖直 +[kazumiMenuGap]。
  ///
  /// 与 [kazumiMenuStyle] 里的 `bottomStart` 配合，面板顶边正好落在按钮底边
  /// 下方 4；下方空间不足被 `MenuAnchor` 翻到上方时，同一份 offset 会让面板
  /// 底边离按钮上边 4，两边间距一致。改用顶边展开（超高锚点）的调用方传
  /// [Offset.zero]。
  final Offset alignmentOffset;
  final MenuStyle? style;

  @override
  Widget build(BuildContext context) {
    return MenuButtonTheme(
      data: MenuButtonThemeData(
        // Submenu entries must use the same inset as ordinary menu items.
        style: _menuItemStyle.merge(MenuButtonTheme.of(context).style),
      ),
      child: MenuAnchor(
        controller: controller,
        consumeOutsideTap: true,
        crossAxisUnconstrained: crossAxisUnconstrained,
        animated: animated && !MediaQuery.disableAnimationsOf(context),
        alignmentOffset: alignmentOffset,
        onOpen: onOpen,
        onClose: onClose,
        style: (style ?? const MenuStyle()).merge(kazumiMenuStyle(context)),
        menuChildren: menuChildren,
        builder: (context, controller, _) => builder(
          context,
          enabled && menuChildren.isNotEmpty
              ? () => controller.isOpen ? controller.close() : controller.open()
              : null,
        ),
      ),
    );
  }
}

/// 菜单里的分隔线：上下各留 4，线本身 1px。
class KazumiMenuDivider extends StatelessWidget {
  const KazumiMenuDivider({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 9,
        child: Center(
          child: Divider(
            height: 1,
            thickness: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      );
}

/// 三点（更多）入口。所有「⋮ → 下拉」的按钮都走这里，
/// 热区、图标尺寸、图标颜色、水波、悬停、菜单对齐方式一次定死。
class KazumiMoreButton extends StatelessWidget {
  const KazumiMoreButton({
    super.key,
    required this.menuChildren,
    this.tooltip = '更多',
    this.icon = Icons.more_vert,
    this.size = kazumiMoreButtonSize,
    this.iconSize = kazumiMoreIconSize,
  });

  final List<Widget> menuChildren;
  final String tooltip;
  final IconData icon;

  /// 热区边长。AppBar 的 actions 槽位是 48，行内表格 40，紧凑档位行 28。
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(kazumiMoreButtonRadius);
    return KazumiMenuButton(
      // 三点都在右侧：菜单右边缘贴按钮，且从**按钮底边下方**展开（bottomEnd）。
      // 横向仍要显式定成 End —— 默认的 Start 会把宽菜单顶出屏幕右边。
      style: const MenuStyle(alignment: AlignmentDirectional.bottomEnd),
      menuChildren: menuChildren,
      builder: (context, toggle) => Tooltip(
        message: tooltip,
        child: SizedBox(
          width: size,
          height: size,
          child: Material(
            type: MaterialType.transparency,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: toggle,
              borderRadius: radius,
              splashColor: colors.onSurface.withValues(
                alpha: ClickFeedback.splashAlpha,
              ),
              highlightColor: colors.onSurface.withValues(
                alpha: ClickFeedback.highlightAlpha,
              ),
              hoverColor: colors.onSurface.withValues(
                alpha: ClickFeedback.hoverAlpha,
              ),
              focusColor: Colors.transparent,
              child: Icon(icon, size: iconSize, color: colors.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}

class KazumiMenuItem extends StatelessWidget {
  const KazumiMenuItem({
    super.key,
    required this.label,
    required this.onPressed,
    this.leadingIcon,
    this.selected,
    this.destructive = false,
    this.requestFocusOnHover = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? leadingIcon;

  /// Null for actions; a bool exposes single-choice selection semantics.
  final bool? selected;
  final bool destructive;
  final bool requestFocusOnHover;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = destructive
        ? colors.error
        : selected == true
        ? colors.primary
        : null;
    final foregroundColor = color == null
        ? null
        : WidgetStateProperty.resolveWith<Color?>(
            (states) => states.contains(WidgetState.disabled) ? null : color,
          );
    return MenuItemButton(
      onPressed: onPressed,
      requestFocusOnHover: requestFocusOnHover,
      style: ButtonStyle(
        foregroundColor: foregroundColor,
        iconColor: foregroundColor,
      ),
      leadingIcon: leadingIcon,
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: selected == null ? null : true,
        child: Text(label, textAlign: TextAlign.start),
      ),
    );
  }
}
