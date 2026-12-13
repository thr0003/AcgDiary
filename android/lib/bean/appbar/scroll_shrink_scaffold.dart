import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';

/// 五个主 tab 页（日记 / 数据库 / 计划表 / 小组件 / 设置）共用的
/// 「往下滑就收顶栏」的 Scaffold。
///
/// 顶栏高度直接跟最外层滚动量走：往上滚多少就矮多少，夹在
/// [minToolbarHeight] 与 [maxToolbarHeight] 之间；滚回顶端再长回来
/// （2026-12-05 用户要求）。不用给每页都塞 ScrollController —— 滚动通知
/// 本来就一路冒泡到 body 外面，`NotificationListener` 直接截就行。
///
/// 实现上刻意让 `body` 保持同一棵树：
/// 高度变化只由这里的 [ValueListenableBuilder] 触发，`body` 还是父页上一
/// 次 build 传进来的那个 widget 实例，`Element.updateChild` 见到 identical
/// 会整棵跳过，所以每帧只重排顶栏，列表 / 日历不会被拖着重建。
class ScrollShrinkScaffold extends StatefulWidget {
  const ScrollShrinkScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.leading,
    this.floatingActionButton,
    this.showAppBar = true,
    this.maxToolbarHeight = 72,
    this.minToolbarHeight = 48,
    this.needTopOffset = false,
    this.initialScrollPixels = 0,
  });

  final Widget title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? leading;
  final Widget? floatingActionButton;

  /// 宽屏（设置页的双栏形态）不要顶栏时传 false：结构不变，只是不挂 AppBar，
  /// 这样宽窄切换不会把 body 子树拆了重建。
  final bool showAppBar;

  /// 展开态 / 收起态高度。默认 72 → 48：收起后只留图标和标题一行，
  /// 比 M3 常规工具栏（56）再矮一档（2026-12-05 用户要求「再缩得短一点」）。
  final double maxToolbarHeight;
  final double minToolbarHeight;

  final bool needTopOffset;

  /// 页面重建时已经带着的滚动位移（日记页把位置接回来了）。
  ///
  /// 不传 = 0。传了就按它算顶栏的**初始**高度：否则第一帧总是全高的 72，
  /// 等 `ScrollMetricsNotification` 报上来才收成 48，看着像闪了一下。
  final double initialScrollPixels;

  @override
  State<ScrollShrinkScaffold> createState() => _ScrollShrinkScaffoldState();
}

class _ScrollShrinkScaffoldState extends State<ScrollShrinkScaffold> {
  /// 当前顶栏高度。滚动时每帧都在变，用 ValueNotifier 让重建只发生在
  /// 这一个 builder 里（不 setState，避免整页跟着刷）。
  late final ValueNotifier<double> _height = ValueNotifier(
    _heightFor(widget.initialScrollPixels),
  );

  @override
  void dispose() {
    _height.dispose();
    super.dispose();
  }

  double _heightFor(double pixels) {
    final span = widget.maxToolbarHeight - widget.minToolbarHeight;
    if (span <= 0) return widget.maxToolbarHeight;
    return (widget.maxToolbarHeight - pixels).clamp(
      widget.minToolbarHeight,
      widget.maxToolbarHeight,
    );
  }

  void _applyPixels(double pixels) {
    final next = _heightFor(pixels);
    // 半像素内不动：滚动一次通常变好几像素，这里只是防抖。
    if ((next - _height.value).abs() < 0.5) return;
    // 排版阶段就改会让 ValueListenableBuilder 在 build 树里 setState
    // （`ScrollMetricsNotification` 是 `applyContentDimensions` 里发出来的，
    // 页面带着滚动位置重建时必现）。推到这一帧之后再改。
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyPixels(pixels);
      });
      return;
    }
    _height.value = next;
  }

  /// 这条通知是不是「页面主滚动」发出来的。
  ///
  /// 只判 `depth == 0` 不够：菜单面板（`MenuAnchor` 里的 `SingleChildScrollView`）
  /// 和输入框自己的滚动条都挂在同一个 `NotificationListener` 下面，也是 depth 0。
  /// 它们一出现就报一条 `pixels = 0` 的 metrics 通知 —— 吃进来顶栏当场弹回全高，
  /// 再被主列表的下一条通知按回去，看起来就是「滚动后点按钮，整页往下闪一下」。
  /// 所以再卡两道：必须是竖直方向，而且真的能滚（`maxScrollExtent > 0`）。
  /// 没内容可滚的滚动条报的 0 没有意义，不能拿它决定顶栏高度。
  bool _isPageScroll(ScrollMetrics metrics, int depth) =>
      depth == 0 &&
      metrics.axis == Axis.vertical &&
      metrics.maxScrollExtent > 0;

  bool _onScroll(ScrollNotification notification) {
    // depth 0 才是页面主滚动：页内的横向滚动、嵌套小列表都不算。
    if (_isPageScroll(notification.metrics, notification.depth)) {
      _applyPixels(notification.metrics.pixels);
    }
    return false;
  }

  /// 首帧 / 换 tab 回来时，Scrollable 会先发一次 metrics 通知；
  /// 靠它把「已经滚到一半」的页面直接摆正，不会先亮一帧全高的栏。
  ///
  /// 只认 `pixels > 0`：真正「已经滚到一半」不可能是 0；报 0 的都是刚被插进
  /// 树的滚动条（菜单面板、输入框内部那个），按 0 算等于把顶栏弹回全高。
  /// 回到顶端要恢复全高这件事由 `jumpTo(0)` 的 [ScrollNotification] 负责。
  bool _onMetrics(ScrollMetricsNotification notification) {
    if (_isPageScroll(notification.metrics, notification.depth) &&
        notification.metrics.pixels > 0) {
      _applyPixels(notification.metrics.pixels);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final listen = widget.showAppBar;
    final scaffold = ValueListenableBuilder<double>(
      valueListenable: _height,
      builder: (context, height, _) {
        return Scaffold(
          appBar: listen
              ? SysAppBar(
                  needTopOffset: widget.needTopOffset,
                  toolbarHeight: height,
                  title: widget.title,
                  actions: widget.actions,
                  leading: widget.leading,
                )
              : null,
          floatingActionButton: widget.floatingActionButton,
          body: widget.body,
        );
      },
    );
    if (!listen) return scaffold;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: scaffold,
      ),
    );
  }
}
