import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:saver_gallery/saver_gallery.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/widgets/award_project.dart';
import 'package:acg_diary/pages/widgets/widget_cover_tile.dart';
import 'package:acg_diary/services/library/widget_store.dart';

const Color _awardBarColor = Color(0xFF9A3412);
const Color _titleBarColor = Color(0xFF041220);

/// 画布底色：中性灰。不跟主题走，保证手机 / 桌面、浅色 / 深色下导出一致。
const Color _canvasBackground = Color(0xFF2F2F2F);

/// 格子圆角，画布单位（1920 宽基准）。
const double _cellRadius = 16;

/// 海报画布：宽固定 1920，高度随内容自然延展。
///
/// 版面里所有尺寸（间距、字号、条高）都以这个画布为基准，预览只是把
/// 整张画布等比缩小显示，所以手机 / 平板 / 桌面看到的比例一致，
/// 导出 PNG 也与屏幕尺寸、分辨率无关。
const double _canvasWidth = 1920;

/// 版式按 1080 宽的设计稿等比放大到当前画布。
const double _canvasScale = _canvasWidth / 1080;
const double _canvasPadding = 24 * _canvasScale;
const double _gap = 24 * _canvasScale;

/// 最佳盘点海报预览：项目标题 + 3/4 列照片墙 + 底部保存 PNG。
class AwardPosterPage extends StatefulWidget {
  const AwardPosterPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<AwardPosterPage> createState() => _AwardPosterPageState();
}

class _AwardPosterPageState extends State<AwardPosterPage> {
  final GlobalKey _posterKey = GlobalKey();

  AwardProject? _project;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _project = WidgetStore.instance.awardProjectById(widget.projectId);
    WidgetStore.instance.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    WidgetStore.instance.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    setState(() {
      _project =
          WidgetStore.instance.awardProjectById(widget.projectId) ?? _project;
    });
  }

  int get _cols {
    final cols = _project?.cols ?? 4;
    return cols == 3 ? 3 : 4;
  }

  void _setCols(int cols) {
    final project = _project;
    if (project == null || project.cols == cols) return;
    WidgetStore.instance.saveAwardProject(project.copyWith(cols: cols));
  }

  /// 海报字号缩放，60%–250%，只影响文字与条高，格子尺寸不变。
  double get _fontScale =>
      (_project?.fontScale ?? 1).clamp(0.6, 2.5).toDouble();

  double _scaled(double base) => base * _fontScale;

  void _bumpFont(double delta) {
    final project = _project;
    if (project == null) return;
    final next = (_fontScale + delta).clamp(0.6, 2.5).toDouble();
    if ((next - _fontScale).abs() < 0.001) return;
    WidgetStore.instance.saveAwardProject(
      project.copyWith(fontScale: double.parse(next.toStringAsFixed(2))),
    );
  }

  /// 导出用的文件名：项目名里的非法字符（Windows 的文件名校验会直接抛错）
  /// 换成空格，过长截断。和日记图片的 `_fileName` 同一套规则。
  String _posterFileName(String name) {
    var base = name.trim();
    if (base.isEmpty) base = '最佳盘点';
    base = base.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), ' ').trim();
    if (base.length > 60) base = base.substring(0, 60).trim();
    return '$base.png';
  }

  Future<void> _exportPoster() async {
    final project = _project;
    if (project == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      final boundary =
          _posterKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return;
      // 画布本身就是按 1920 宽设计的，导出就 1:1 出（1920 像素宽），
      // 文字按设计尺寸直接画，没有缩放插值，反而最锐利。
      // 原来这里固定 2 倍：19 条的海报会变成 3840 × 6600（2500 万像素），
      // PNG 编码 + 传相册要十秒左右；而且长边常超过手机 GPU 的 4096 纹理
      // 上限，会退回软件光栅化，慢上加慢。
      // 只有长边超过 8192（条目特别多、字号放很大）才按上限把倍率折下来。
      final size = boundary.size;
      final longest = math.max(size.width, size.height);
      final pixelRatio = longest <= 0 ? 1.0 : math.min(1.0, 8192 / longest);
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return;
      final bytes = data.buffer.asUint8List();
      final name = _posterFileName(project.name);
      // 手机直接进相册（和日记图片保存同一套 SaverGallery），不弹系统的
      // 「保存到…」对话框：SAF 那条路返回的不是可写路径，还得把整张图塞进
      // 内存，多一步反而更容易失败。桌面仍然走另存为。
      if (Platform.isAndroid || Platform.isIOS) {
        final saved = await SaverGallery.saveImage(
          bytes,
          fileName: name,
          skipIfExists: false,
        );
        if (!saved.isSuccess) {
          throw StateError(saved.errorMessage ?? 'Gallery save failed');
        }
        if (!mounted) return;
        KazumiDialog.showToast(message: '海报已保存到相册');
        return;
      }
      final picked = await FilePicker.platform.saveFile(
        dialogTitle: '保存海报',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: const ['png'],
      );
      if (picked == null || picked.isEmpty) return;
      final target = picked.toLowerCase().endsWith('.png')
          ? picked
          : '$picked.png';
      await File(target).writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      KazumiDialog.showToast(message: '海报已保存到 $target');
    } catch (e) {
      if (!mounted) return;
      KazumiDialog.showToast(message: '导出海报失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final project = _project;
    if (project == null) {
      return Scaffold(
        appBar: SysAppBar(needTopOffset: false),
        body: const Center(child: LoadingIndicator()),
      );
    }
    final cols = _cols;
    return Scaffold(
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 68,
        title: const Text('海报预览'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              children: [
                _ColChip(
                  label: '3 列',
                  selected: cols == 3,
                  onTap: () => _setCols(3),
                ),
                const SizedBox(width: 6),
                _ColChip(
                  label: '4 列',
                  selected: cols == 4,
                  onTap: () => _setCols(4),
                ),
                Container(
                  width: 1,
                  height: 20,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: theme.colorScheme.outlineVariant,
                ),
                _FontButton(
                  icon: Icons.text_decrease,
                  tooltip: '缩小字号',
                  onTap: _fontScale <= 0.6 ? null : () => _bumpFont(-0.1),
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    '${(_fontScale * 100).round()}%',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                _FontButton(
                  icon: Icons.text_increase,
                  tooltip: '放大字号',
                  onTap: _fontScale >= 2.5 ? null : () => _bumpFont(0.1),
                ),
              ],
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              // 不用滚动：整张海报按可用高度等比缩小，一屏永远看得全。
              // FittedBox 只缩放显示，RepaintBoundary 里的版面仍是画布原尺寸
              //（1920 × 内容高），所以导出的 PNG 不受预览缩放影响。
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Center(
                  // 画布底色和页面背景几乎一样，描一圈淡淡的边标出纸面范围。
                  // 边框在 RepaintBoundary 外面，不会进导出的 PNG。
                  child: Container(
                    foregroundDecoration: BoxDecoration(
                      border: Border.all(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.24,
                        ),
                        width: 1,
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: _canvasWidth,
                        child: RepaintBoundary(
                          key: _posterKey,
                          child: Container(
                            color: _canvasBackground,
                            padding: const EdgeInsets.fromLTRB(
                              _canvasPadding,
                              _canvasPadding * 2 / 3,
                              _canvasPadding,
                              _canvasPadding * 4 / 3,
                            ),
                            child: Column(
                              children: [
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    _canvasPadding / 2,
                                    _canvasPadding * 3 / 4,
                                    _canvasPadding / 2,
                                    _canvasPadding * 5 / 3,
                                  ),
                                  child: Text(
                                    project.name,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.headlineMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          height: 1.2,
                                          // 固定基准字号，不跟随系统字号设置，
                                          // 否则不同设备导出的海报会不一样。
                                          fontSize: _scaled(72 * _canvasScale),
                                        ),
                                  ),
                                ),
                                _buildGrid(project, cols),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: FilledButton.icon(
                onPressed: _exporting ? null : _exportPoster,
                icon: _exporting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: const Text('保存海报'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(AwardProject project, int cols) {
    final awards = project.awards;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cellWidth = (width - _gap * (cols - 1)) / cols;
        // 2:3 贴住大多数番剧封面的比例，cover 填满格子，条和图同宽。
        final coverHeight = cellWidth * 3 / 2;
        // 奖项条 / 番名条叠在封面里，格子高就是封面高。
        final cellHeight = coverHeight;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final award in awards)
              SizedBox(
                width: cellWidth,
                height: cellHeight,
                child: _PosterCell(
                  award: award,
                  cellWidth: cellWidth,
                  coverHeight: coverHeight,
                  fontScale: _fontScale,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ColChip extends StatelessWidget {
  const _ColChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? colors.secondaryContainer
              : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected
                ? colors.onSecondaryContainer
                : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}

/// 工具栏上的字号 −/+ 小方块。
class _FontButton extends StatelessWidget {
  const _FontButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 17,
            color: enabled ? colors.onSurfaceVariant : colors.outlineVariant,
          ),
        ),
      ),
    );
  }
}

/// 海报里的一格：封面填满 2:3 格子（cover），顶部橙条奖项、底部深蓝条番名，
/// 两条各自从图片边缘往图里渐隐；条高跟着字号走，大字也压得住。
class _PosterCell extends StatelessWidget {
  const _PosterCell({
    required this.award,
    required this.cellWidth,
    required this.coverHeight,
    required this.fontScale,
  });

  final AwardItem award;
  final double cellWidth;
  final double coverHeight;
  final double fontScale;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasCover = award.coverPath.isNotEmpty || award.coverUrl.isNotEmpty;
    final textWidth = math.max(0.0, cellWidth - 48 * _canvasScale);
    // 奖项名只走一行（放不下时等比缩小，绝不拆成「最佳动 / 画」）；
    // 番名最多两行。字号、内边距按画布等比标定，两条高度分别按行数算，
    // 合计最多占封面 68%，3 列这种窄格子也不会把封面糊死。
    final awardBarHeight = math.min(
      math.max(
        56 * _canvasScale,
        36 * _canvasScale * fontScale * 1.45 + 24 * _canvasScale,
      ),
      coverHeight * 0.28,
    );
    final titleBarHeight = math.min(
      math.max(
        72 * _canvasScale,
        32 * _canvasScale * fontScale * 1.18 * 2 + 24 * _canvasScale,
      ),
      coverHeight * 0.40,
    );
    return SizedBox(
      width: cellWidth,
      height: coverHeight,
      // 预览会按小数比例缩放，条和图的边界一旦落在半个像素上，
      // Skia 抗锯齿会让最外一列条半透明，透出下面白色的封面边缘，
      // 看起来就是「条比图窄一点、两边露白」。这里把整格裁剪，
      // 同时让图和两条各向外多画 4px，边缘的抗锯齿部分落到裁剪区外，
      // 条与图就严格同宽、同边；圆角也由这层裁剪统一给出。
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_cellRadius),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            // 封面同样向外多铺 4px，让图片自身的抗锯齿边缘也落到裁剪区外，
            // 可见范围里不会出现「图比条多出半像素」的浅色缝。
            Positioned(
              left: -4,
              right: -4,
              top: -4,
              bottom: -4,
              child: hasCover
                  ? WidgetCoverTile(
                      path: award.coverPath,
                      url: award.coverUrl,
                      fit: BoxFit.cover,
                    )
                  : ColoredBox(color: colors.surfaceContainerHighest),
            ),
            Positioned(
              left: -4,
              right: -4,
              top: -4,
              height: awardBarHeight + 4,
              child: _bar(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  // 前 55% 保持接近实色，之后才渐隐，整条看起来才够深。
                  colors: [
                    _awardBarColor,
                    Color(0xF29A3412),
                    Color(0x339A3412),
                  ],
                  stops: [0.0, 0.55, 1.0],
                ),
                text: award.title,
                fontSize: 36 * _canvasScale * fontScale,
                textWidth: textWidth,
                singleLine: true,
              ),
            ),
            Positioned(
              left: -4,
              right: -4,
              bottom: -4,
              height: titleBarHeight + 4,
              child: _bar(
                gradient: const LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    _titleBarColor,
                    Color(0xF2041220),
                    Color(0x33041220),
                  ],
                  stops: [0.0, 0.55, 1.0],
                ),
                text: award.animeTitle,
                fontSize: 32 * _canvasScale * fontScale,
                textWidth: textWidth,
                singleLine: false,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar({
    required Gradient gradient,
    required String text,
    required double fontSize,
    required double textWidth,
    required bool singleLine,
  }) {
    final style = TextStyle(
      color: Colors.white,
      fontSize: fontSize,
      height: 1.18,
      fontWeight: FontWeight.w500,
    );
    final label = singleLine
        // 单行不设宽约束，交给外层 FittedBox 缩到条内。
        ? Text(text, maxLines: 1, softWrap: false, style: style)
        : SizedBox(
            width: textWidth,
            child: Text(
              text,
              // 长标题折两行，超过两行才省略。
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: style,
            ),
          );
    return DecoratedBox(
      decoration: BoxDecoration(gradient: gradient),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 24 * _canvasScale,
          vertical: 10 * _canvasScale,
        ),
        child: Center(
          // 字号调太大时整块等比缩回条内，不会溢出或压到相邻格子。
          child: FittedBox(fit: BoxFit.scaleDown, child: label),
        ),
      ),
    );
  }
}
