import 'package:flutter/material.dart';
import 'package:acg_diary/bean/widget/error_widget.dart';

/// 条目接口暂时取不到数据时的占位。
///
/// 以前这里带一个「加速设置」入口，网络设置整页砍掉后没有可跳的地方了，
/// 只留重试。
class BangumiMirrorErrorWidget extends StatelessWidget {
  const BangumiMirrorErrorWidget({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => GeneralErrorWidget(
    title: '暂时无法加载番剧',
    errMsg: '请检查网络连接后重试。',
    icon: Icons.cloud_off_rounded,
    onRetry: onRetry,
  );
}
