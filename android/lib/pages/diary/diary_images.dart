import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:saver_gallery/saver_gallery.dart';

import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/utils/device.dart';
import 'package:acg_diary/utils/image_decode.dart';

/// 日记图片的网格与全屏查看（查看页 / 编辑页共用）。
///
/// 网格规则（查看页）：
/// - 1 张：不裁剪，完整显示（高度封顶 420，居中）；
/// - 2 张：一行两列，正方形裁剪；
/// - 3–9 张：每行三列，正方形裁剪；
/// - 9 张以上：只铺 9 格，第九张盖「+N」，其余的全屏里左右划动看。
///
/// 全屏（`BoxFit.contain`，不裁剪）：
/// - 手机：双指缩放、双击 1x↔2.5x、放大后单指拖动平移、单击（放大时先回正）退出；
/// - 桌面：滚轮以指针为锚点缩放、按住左键拖动平移、双击 1x↔2.5x、
///   点左右箭头（或键盘 ←/→）翻页、左上角叉号 / Esc 退出、
///   右键菜单（保存 / 复制路径）。桌面单击不退出：拖动平移太容易误触。
/// - 两端顶栏都常驻「保存」按钮（2026-12-03 统一，取代手机端原来的长按保存）。
class DiaryImageGrid extends StatelessWidget {
  const DiaryImageGrid({
    super.key,
    required this.paths,
    required this.title,
    this.maxInline = 9,
  });

  /// 全部图片的绝对路径，顺序即显示顺序。
  final List<String> paths;

  /// 保存图片时的文件名前缀（日记标题 / 日期）。
  final String title;

  /// 网格里最多铺几格，多出来的走「+N」。
  final int maxInline;

  @override
  Widget build(BuildContext context) {
    if (paths.isEmpty) return const SizedBox.shrink();

    // 单张：完整显示，不裁剪。
    if (paths.length == 1) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          // 用 Center 给图片松约束：Image 会按自身比例缩到约束内（不裁剪、不留边），
          // 若这里是紧宽度，RenderImage 只能撑满宽度再用 contain 补边。
          child: LayoutBuilder(
            builder: (context, box) => Center(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () => DiaryImageViewer.open(
                    context,
                    paths: paths,
                    initialIndex: 0,
                    title: title,
                  ),
                  child: Image.file(
                    File(paths.first),
                    fit: BoxFit.contain,
                    // 再大也就到容器宽度，按原图分辨率解码纯浪费内存。
                    cacheWidth: imageDecodeWidth(context, box.maxWidth),
                    errorBuilder: (context, error, stackTrace) => Container(
                      width: 160,
                      height: 160,
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final columns = paths.length == 2 ? 2 : 3;
    final visible = paths.length > maxInline ? maxInline : paths.length;
    final hidden = paths.length - visible;

    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        final cell = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var i = 0; i < visible; i++)
              SizedBox(
                width: cell,
                height: cell,
                child: DiaryImageTile(
                  path: paths[i],
                  radius: 10,
                  fit: BoxFit.cover,
                  badge: i == visible - 1 && hidden > 0 ? '+$hidden' : null,
                  onTap: () => DiaryImageViewer.open(
                    context,
                    paths: paths,
                    initialIndex: i,
                    title: title,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 卡片里的一排预览图：格子边长永远按「一行三列」算，1 张 / 2 张也不放大、
/// 不居中，所以图片多少张卡片高度都是整齐的。第 4 张起收起，第三张盖「+N」。
class DiaryImageStrip extends StatelessWidget {
  const DiaryImageStrip({
    super.key,
    required this.paths,
    required this.title,
    this.maxInline = 3,
    this.maxCell = 106,
    this.gap = 8,
    this.radius = 8,
  });

  final List<String> paths;

  /// 全屏保存时的文件名前缀（日记标题 / 日期）。
  final String title;

  /// 一行最多几格，也是算格子宽度用的列数。
  final int maxInline;

  /// 格子边长上限。电脑端卡片是通栏长条，纯按宽度算会算出 300 多的巨图，
  /// 所以卡一个上限：106 略大于手机端一行三列的自然宽度（332 → 105.33），
  /// 手机端几乎不变，只收紧电脑端。
  final double maxCell;

  final double gap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (paths.isEmpty) return const SizedBox.shrink();

    final visible = paths.length > maxInline ? maxInline : paths.length;
    final hidden = paths.length - visible;

    return LayoutBuilder(
      builder: (context, constraints) {
        final rawCell =
            (constraints.maxWidth - gap * (maxInline - 1)) / maxInline;
        final cell = rawCell > maxCell ? maxCell : rawCell;
        return Row(
          children: [
            for (var i = 0; i < visible; i++) ...[
              if (i > 0) SizedBox(width: gap),
              SizedBox(
                width: cell,
                height: cell,
                child: DiaryImageTile(
                  path: paths[i],
                  radius: radius,
                  fit: BoxFit.cover,
                  badge: i == visible - 1 && hidden > 0 ? '+$hidden' : null,
                  onTap: () => DiaryImageViewer.open(
                    context,
                    paths: paths,
                    initialIndex: i,
                    title: title,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 一张图：方形/自适应裁剪 + 可选的「+N」遮罩。
class DiaryImageTile extends StatelessWidget {
  const DiaryImageTile({
    super.key,
    required this.path,
    required this.onTap,
    this.fit = BoxFit.cover,
    this.radius = 0,
    this.badge,
  });

  final String path;
  final VoidCallback onTap;
  final BoxFit fit;
  final double radius;

  /// 盖在右下角的「+N」，非空时整张加暗遮罩。
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              child: LayoutBuilder(
                // 格子只有一百出头，按原图解码等于白烧内存和一次解码时间。
                builder: (context, box) => Image.file(
                  File(path),
                  fit: fit,
                  cacheWidth: imageDecodeWidth(context, box.maxWidth),
                  errorBuilder: (context, error, stackTrace) => ColoredBox(
                    color: colors.surfaceContainerHighest,
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (badge != null)
            // 遮罩不吃点击：点哪儿都落到下面的 InkWell。
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 全屏看图：左右翻页、可缩放、顶栏常驻「保存」。
class DiaryImageViewer extends StatefulWidget {
  const DiaryImageViewer({
    super.key,
    required this.paths,
    required this.initialIndex,
    required this.title,
    this.desktopMode,
  });

  final List<String> paths;
  final int initialIndex;
  final String title;

  /// 只给测试用：强制按桌面 / 移动端跑，不传就按真实平台判断。
  final bool? desktopMode;

  /// 整页盖在最上层（根导航器），不跟底部导航壳走。
  static Future<void> open(
    BuildContext context, {
    required List<String> paths,
    required int initialIndex,
    required String title,
  }) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (context, animation, secondaryAnimation) =>
            DiaryImageViewer(
              paths: paths,
              initialIndex: initialIndex,
              title: title,
            ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  State<DiaryImageViewer> createState() => _DiaryImageViewerState();
}

class _DiaryImageViewerState extends State<DiaryImageViewer> {
  /// 双指最多放大到 5 倍，双击固定到 2.5 倍。
  static const double _maxScale = 5;
  static const double _doubleTapScale = 2.5;

  /// 判定「已放大」的阈值：留一点余量，免得 1.0 的抖动把翻页锁死。
  static const double _zoomEpsilon = 1.01;

  late final PageController _controller = PageController(
    initialPage: widget.initialIndex,
  );
  final GlobalKey _stackKey = GlobalKey();
  final FocusNode _focusNode = FocusNode();

  /// 每页一个变换矩阵：缩放跟着页走，翻页时把别的页清回 1x。
  final Map<int, TransformationController> _transforms = {};

  late int _index = widget.initialIndex;
  bool _saving = false;

  /// 当前页是否放大中：放大时 PageView 让位给平移。
  bool _zoomed = false;

  /// 屏幕上按着几根手指：≥2 立刻停掉翻页，双指缩放才抢得到手势。
  int _pointers = 0;

  Offset _doubleTapPos = Offset.zero;

  bool get _desktop => widget.desktopMode ?? isDesktop();

  TransformationController _transformAt(int index) =>
      _transforms.putIfAbsent(index, TransformationController.new);

  double _scaleAt(int index) => _transformAt(index).value.getMaxScaleOnAxis();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    for (final transform in _transforms.values) {
      transform.dispose();
    }
    super.dispose();
  }

  /// 手指落了 / 抬了：只在「单指↔多指」切换时重建，别每帧刷。
  void _trackPointer(int delta) {
    final before = _pointers;
    _pointers = math.max(0, _pointers + delta);
    if ((before > 1) != (_pointers > 1)) setState(() {});
  }

  /// 把当前页的缩放状态同步到 `_zoomed`（PageView 的 physics 靠它）。
  void _syncZoom() {
    final zoomed = _scaleAt(_index) > _zoomEpsilon;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
  }

  void _resetZoom(int index) {
    _transformAt(index).value = Matrix4.identity();
    _syncZoom();
  }

  /// 双击：1x ↔ 2.5x，以双击点为锚点，手指底下那点不动。
  void _toggleZoom(int index) {
    final transform = _transformAt(index);
    if (_scaleAt(index) > _zoomEpsilon) {
      transform.value = Matrix4.identity();
    } else {
      final size = MediaQuery.sizeOf(context);
      const scale = _doubleTapScale;
      // 矩阵先平移后缩放：p' = s·p + t，要让双击点原地不动就得 t = p·(1-s)，
      // 再夹到 [边长·(1-s), 0]，免得放大后露出黑边。
      final dx = math.max(
        size.width * (1 - scale),
        math.min(0.0, _doubleTapPos.dx * (1 - scale)),
      );
      final dy = math.max(
        size.height * (1 - scale),
        math.min(0.0, _doubleTapPos.dy * (1 - scale)),
      );
      transform.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1);
    }
    _syncZoom();
  }

  void _rememberDoubleTap(Offset globalPosition) {
    final box = _stackKey.currentContext?.findRenderObject();
    _doubleTapPos = box is RenderBox
        ? box.globalToLocal(globalPosition)
        : globalPosition;
  }

  /// 单击：放大时先回正，没放大才退出全屏。
  void _onPageTap(int index) {
    // 桌面端单击一律不退出：平移拖动动辄几十像素，误触代价太大。
    if (_desktop) return;

    if (_scaleAt(index) > _zoomEpsilon) {
      _resetZoom(index);
      return;
    }
    Navigator.of(context).pop();
  }

  /// 右键：桌面弹小菜单，手机（触控笔）直接保存。
  Future<void> _onSecondaryTap(Offset globalPosition, int index) async {
    if (!_desktop) {
      await _save(index);
      return;
    }

    final overlay = Overlay.of(context).context.findRenderObject();
    final size = overlay is RenderBox
        ? overlay.size
        : MediaQuery.sizeOf(context);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        size.width - globalPosition.dx,
        size.height - globalPosition.dy,
      ),
      items: const [
        PopupMenuItem<String>(value: 'save', child: Text('保存这张图片')),
        PopupMenuItem<String>(value: 'copy', child: Text('复制图片路径')),
      ],
    );
    // 菜单关掉后焦点要还给页面，不然 ←/→ 和 Esc 全哑了。
    _focusNode.requestFocus();

    switch (selected) {
      case 'save':
        await _save(index);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: widget.paths[index]));
        _toast('图片路径已复制');
    }
  }

  /// 翻页：桌面点左右箭头 / 按 ←/→，手机靠横向划动。
  void _step(int delta) {
    final target = _index + delta;
    if (target < 0 || target >= widget.paths.length) return;
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  /// 文件名：`<标题>_<序号>.<原扩展名>`，标题里的非法字符去掉。
  String _fileName(int index) {
    var base = widget.title.trim();
    if (base.isEmpty) base = '日记图片';
    base = base.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), ' ').trim();
    if (base.length > 40) base = base.substring(0, 40).trim();
    final ext = p.extension(widget.paths[index]).replaceFirst('.', '');
    return '${base}_${index + 1}.${ext.isEmpty ? 'jpg' : ext}';
  }

  Future<void> _save(int index) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await File(widget.paths[index]).readAsBytes();
      final name = _fileName(index);

      if (_desktop) {
        final target = await FilePicker.platform.saveFile(
          dialogTitle: '保存图片',
          fileName: name,
          type: FileType.custom,
          allowedExtensions: [p.extension(name).replaceFirst('.', '')],
          bytes: bytes,
          lockParentWindow: true,
        );
        if (target == null) return;
        _toast('图片已保存');
        return;
      }

      final result = await SaverGallery.saveImage(
        bytes,
        fileName: name,
        skipIfExists: false,
      );
      if (!result.isSuccess) {
        throw StateError(result.errorMessage ?? 'Gallery save failed');
      }
      _toast('已保存到相册');
    } catch (e) {
      _toast('保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    KazumiDialog.showToast(context: context, message: message);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.paths.length;
    return Scaffold(
      backgroundColor: Colors.black,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
        },
        child: Focus(
          focusNode: _focusNode,
          autofocus: true,
          child: _buildBody(context, total),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, int total) {
    return Stack(
      key: _stackKey,
      children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: (_) => _trackPointer(1),
            onPointerUp: (_) => _trackPointer(-1),
            onPointerCancel: (_) => _trackPointer(-1),
            child: PageView.builder(
              controller: _controller,
              // 放大中或多指按住时不让翻页，否则双指缩放会被横向拖动抢走。
              physics: _zoomed || _pointers > 1
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: total,
              onPageChanged: (value) {
                setState(() {
                  _index = value;
                  _zoomed = false;
                });
                // 翻走的页恢复 1x，回来还是原样。
                for (final entry in _transforms.entries) {
                  if (entry.key != value) {
                    entry.value.value = Matrix4.identity();
                  }
                }
              },
              itemBuilder: (context, index) => _buildPage(index),
            ),
          ),
        ),

        // 桌面端的左右箭头：只在该端显示，手机上靠划动。
        if (_desktop && total > 1 && !_zoomed) ...[
          Positioned(
            left: 16,
            top: 0,
            bottom: 0,
            child: Center(
              child: _navButton(
                icon: Icons.chevron_left,
                tooltip: '上一张',
                onPressed: _index > 0 ? () => _step(-1) : null,
              ),
            ),
          ),
          Positioned(
            right: 16,
            top: 0,
            bottom: 0,
            child: Center(
              child: _navButton(
                icon: Icons.chevron_right,
                tooltip: '下一张',
                onPressed: _index < total - 1 ? () => _step(1) : null,
              ),
            ),
          ),
        ],

        // 顶部一行：左边「关闭」，右边「保存 + 页码」。
        // 保存改成顶栏常驻的文字按钮（用户 2026-12-03 定，双端统一）：以前手机要
        // 长按、桌面要右键，藏得太深；现在「保存」两个字一直挂着，点一下就行。
        // 位置也按用户的习惯放在右手边（页码左边）—— 右手拇指够得着，也不挡画面。
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
              child: Row(
                children: [
                  _circleButton(
                    icon: Icons.close,
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  _saveButton(),
                  if (total > 1) ...[
                    const SizedBox(width: 12),
                    Text(
                      '${_index + 1} / $total',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 顶栏常驻的「保存」：黑底上的半透明胶囊，和页码同一行同一高度、在它左边。
  ///
  /// 保存中把字变淡并拒绝重复点击，**文字不变**（换成「保存中…」会让胶囊忽宽忽窄）。
  Widget _saveButton() {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _saving ? null : () => _save(_index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Text(
            '保存',
            style: TextStyle(
              color: Colors.white.withValues(alpha: _saving ? 0.45 : 0.92),
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _navButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return _circleButton(
      icon: icon,
      tooltip: tooltip,
      onPressed: onPressed,
      size: 48,
      iconSize: 30,
    );
  }

  /// 黑底上的圆形按钮：半透明底色 + 白图标，禁用时整体变淡。
  Widget _circleButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    double size = 40,
    double iconSize = 22,
  }) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: enabled ? 0.12 : 0.05),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: Colors.white.withValues(alpha: enabled ? 0.92 : 0.28),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPage(int index) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _onPageTap(index),
      onDoubleTapDown: (details) => _rememberDoubleTap(details.globalPosition),
      onDoubleTap: () => _toggleZoom(index),
      // 桌面上按住左键多半是要拖动平移，桌面端不接长按。
      // 手机端原来长按即保存，现在统一走顶栏那颗常驻「保存」（用户 2026-12-03 定）。
      onSecondaryTapUp: (details) =>
          _onSecondaryTap(details.globalPosition, index),
      child: InteractiveViewer(
        transformationController: _transformAt(index),
        minScale: 1,
        maxScale: _maxScale,
        // 拖到图片边缘就停住，不出现越界的黑边。
        boundaryMargin: EdgeInsets.zero,
        onInteractionUpdate: (_) => _syncZoom(),
        onInteractionEnd: (_) => _syncZoom(),
        child: Center(
          child: Image.file(
            File(widget.paths[index]),
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 40,
            ),
          ),
        ),
      ),
    );
  }
}
