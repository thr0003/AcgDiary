import 'package:flutter/material.dart';

import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/settings/settings_list.dart';
import 'package:acg_diary/bean/widget/split_list_row.dart';
import 'package:acg_diary/request/core/dio_factory.dart';
import 'package:acg_diary/request/core/ech_transport.dart';
import 'package:acg_diary/services/network/automatic_priority.dart';
import 'package:acg_diary/services/network/bangumi_acceleration.dart';
import 'package:acg_diary/services/network/image_acceleration.dart';
import 'package:acg_diary/services/network/mirror_source.dart';
import 'package:acg_diary/services/network/network_health.dart';
import 'package:acg_diary/services/storage/storage.dart';

/// 番剧接口与图片的两条通道 + 镜像来源。
///
/// 接口和图片是两条独立的路（镜像覆盖范围不同、图片镜像又是另一家），所以
/// 分开选；「镜像选择」是自动档降级与镜像档共同的目的地。
///
/// 选项多但都是单选，逐条铺开会占满一屏，所以每组压成一行、点击后弹出选择
/// 器：四组一屏看完，说明文字跟着选项进弹层，不在页面上占位。
class NetworkSettingsPage extends StatefulWidget {
  const NetworkSettingsPage({super.key});

  @override
  State<NetworkSettingsPage> createState() => _NetworkSettingsPageState();
}

/// 一个可选档位：值、显示名、可选说明（只有「镜像」档有）。
class _Choice<T> {
  const _Choice(this.value, this.label, [this.hint]);

  final T value;
  final String label;
  final String? hint;
}

class _NetworkSettingsPageState extends State<NetworkSettingsPage> {
  late BangumiAcceleration _bangumiMode = BangumiAcceleration.current;
  late ImageAcceleration _imageMode = ImageAcceleration.current;
  late MirrorSource _mirrorSource = MirrorSource.current;
  late AutomaticPriority _priority = AutomaticPriority.current;

  /// 换通道后旧连接还挂在旧路由上，必须重建；健康度也要清零，否则上一条路
  /// 的失败记录会把新选择立刻打回降级。
  void _apply() {
    DioFactory.reset();
    EchTransport.reset();
    NetworkHealth.reset();
  }

  Future<void> _saveBangumi(BangumiAcceleration mode) async {
    if (mode == _bangumiMode) return;
    setState(() => _bangumiMode = mode);
    await GStorage.putSetting(SettingsKeys.bangumiAcceleration, mode.name);
    _apply();
  }

  Future<void> _saveImage(ImageAcceleration mode) async {
    if (mode == _imageMode) return;
    setState(() => _imageMode = mode);
    await GStorage.putSetting(SettingsKeys.imageAcceleration, mode.name);
    _apply();
  }

  Future<void> _saveMirror(MirrorSource source) async {
    if (source == _mirrorSource) return;
    setState(() => _mirrorSource = source);
    await GStorage.putSetting(SettingsKeys.mirrorSource, source.name);
    _apply();
  }

  Future<void> _savePriority(AutomaticPriority priority) async {
    if (priority == _priority) return;
    setState(() => _priority = priority);
    await GStorage.putSetting(SettingsKeys.automaticPriority, priority.name);
    _apply();
  }

  /// 窄屏用底部弹层（拇指可达），宽屏用居中弹窗（不横跨整个窗口）。
  Future<T?> _pick<T>({
    required List<_Choice<T>> choices,
    required T current,
  }) async {
    final body = _PickerBody<T>(choices: choices, current: current);
    if (MediaQuery.sizeOf(context).width < 600) {
      return showModalBottomSheet<T>(
        context: context,
        showDragHandle: true,
        builder: (_) => body,
      );
    }
    return showDialog<T>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: body,
        ),
      ),
    );
  }

  Future<void> _pickBangumi() async {
    final picked = await _pick<BangumiAcceleration>(
      choices: [
        for (final mode in BangumiAcceleration.values)
          _Choice(mode, mode.label, mode.description),
      ],
      current: _bangumiMode,
    );
    if (picked != null) await _saveBangumi(picked);
  }

  Future<void> _pickImage() async {
    final picked = await _pick<ImageAcceleration>(
      choices: [
        for (final mode in ImageAcceleration.values)
          _Choice(mode, mode.label, mode.description),
      ],
      current: _imageMode,
    );
    if (picked != null) await _saveImage(picked);
  }

  Future<void> _pickMirror() async {
    final picked = await _pick<MirrorSource>(
      choices: [
        for (final source in MirrorSource.values) _Choice(source, source.label),
      ],
      current: _mirrorSource,
    );
    if (picked != null) await _saveMirror(picked);
  }

  Future<void> _pickPriority() async {
    final picked = await _pick<AutomaticPriority>(
      choices: [
        for (final priority in AutomaticPriority.values)
          _Choice(priority, priority.label),
      ],
      current: _priority,
    );
    if (picked != null) await _savePriority(picked);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: const Text('网络设置'),
      body: SettingsList(
        sections: [
          SettingsSection(
            tiles: [
              _ChoiceRow(
                label: '番剧条目加速',
                value: _bangumiMode.label,
                onTap: _pickBangumi,
              ),
              _ChoiceRow(
                label: '图片加速',
                value: _imageMode.label,
                onTap: _pickImage,
              ),
              _ChoiceRow(
                label: '镜像选择',
                value: _mirrorSource.label,
                onTap: _pickMirror,
              ),
              _ChoiceRow(
                label: '自动优先',
                value: _priority.label,
                onTap: _pickPriority,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      statesController: SplitListRow.statesOf(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style:
                    textTheme.bodyLarge?.copyWith(color: colorScheme.onSurface),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              value,
              style: textTheme.bodyMedium?.copyWith(color: colorScheme.primary),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerBody<T> extends StatelessWidget {
  const _PickerBody({required this.choices, required this.current});

  final List<_Choice<T>> choices;
  final T current;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          for (final choice in choices)
            InkWell(
              onTap: () => Navigator.of(context).pop(choice.value),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  choice.hint == null ? 13 : 10,
                  16,
                  choice.hint == null ? 13 : 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            choice.label,
                            style: textTheme.bodyLarge
                                ?.copyWith(color: colorScheme.onSurface),
                          ),
                          if (choice.hint != null)
                            Text(
                              choice.hint!,
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (choice.value == current)
                      Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: colorScheme.primary,
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
