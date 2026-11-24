import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:acg_diary/bean/appbar/sys_app_bar.dart';
import 'package:acg_diary/bean/dialog/dialog_helper.dart';
import 'package:acg_diary/bean/widget/loading_indicator.dart';
import 'package:acg_diary/modules/widgets/award_project.dart';
import 'package:acg_diary/pages/widgets/widget_cover_tile.dart';
import 'package:acg_diary/services/library/widget_store.dart';

const Color _awardBarColor = Color(0xFF9A3412);
const Color _titleBarColor = Color(0xFF041220);

/// 最佳盘点海报预览：项目标题 + 3/4 列照片墙 + 底部保存 PNG。
class AwardPosterPage extends StatefulWidget {
  const AwardPosterPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<AwardPosterPage> createState() => _AwardPosterPageState();
}

class _AwardPosterPageState extends State<AwardPosterPage> {
  static const double _gap = 10;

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

  Future<void> _exportPoster() async {
    final project = _project;
    if (project == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      final boundary =
          _posterKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final bytes = data.buffer.asUint8List();
      final picked = await FilePicker.platform.saveFile(
        dialogTitle: '保存海报',
        fileName: '${project.name}.png',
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
              // FittedBox 只缩放显示，RepaintBoundary 里的版面仍是原尺寸，
              // 所以导出的 PNG 不受预览缩放影响。
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final posterWidth = constraints.maxWidth < 1080
                        ? constraints.maxWidth
                        : 1080.0;
                    return Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: posterWidth,
                          child: RepaintBoundary(
                            key: _posterKey,
                            child: Container(
                              color: theme.scaffoldBackgroundColor,
                              padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      4,
                                      6,
                                      4,
                                      18,
                                    ),
                                    child: Text(
                                      project.name,
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.headlineMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            fontSize: _scaled(
                                              theme
                                                      .textTheme
                                                      .headlineMedium
                                                      ?.fontSize ??
                                                  28,
                                            ),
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
                    );
                  },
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
        // 2:3 贴住大多数番剧封面的比例，contain 后基本不留边。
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

/// 海报里的一格：封面完整显示（contain，2:3），顶部橙条奖项、底部深蓝条番名，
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
    final hasCover =
        award.coverPath.isNotEmpty || award.coverUrl.isNotEmpty;
    // 标题最多两行，条高跟着字号走：100% 时 56，250% 时约 98。
    // 上下两条合计不超过格子高的九成，窄窗口 / 超大字时也不会互相压住。
    final barHeight = math.min(
      math.max(56.0, 15 * fontScale * 2.6),
      coverHeight * 0.45,
    );
    return SizedBox(
      width: cellWidth,
      height: coverHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasCover)
            WidgetCoverTile(
              path: award.coverPath,
              url: award.coverUrl,
              fit: BoxFit.contain,
            )
          else
            ColoredBox(color: colors.surfaceContainerHighest),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: barHeight,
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
              fontSize: 15 * fontScale,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: barHeight,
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
              fontSize: 14 * fontScale,
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar({
    required Gradient gradient,
    required String text,
    required double fontSize,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(gradient: gradient),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Center(
          child: Text(
            text,
            // 长标题折两行，超过两行才省略。
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              height: 1.18,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
