import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';

/// 点一次同步之后的结果弹窗（双端同一份文件）。
///
/// 为什么不用 toast：同步的结果分好几种 —— 已是最新、上传了、从云端换掉了、
/// 这次没同步、被服务端限流、账号不对 —— 每种情况用户下一步要做的事都不一样，
/// 一句话的 toast 承载不了。这里把 [SyncReport] 翻译成两句：
///
/// - **标题**：一句话结论，配图标和颜色，扫一眼就知道成没成；
/// - **一行摘要**：这次实际搬了多少东西，或者一句最简短的原因。
///
/// 2026-12-05 用户要求「只留标题和一行」：原来每条还带一段灰色建议（去哪儿填
/// 地址、用什么密码、冷静 30 分钟……）全部删掉，弹窗只留结论。真需要排查时，
/// 失败弹窗底部那行「本轮共发出 N 个请求」还在。
class SyncResultDialog {
  SyncResultDialog._();

  static Future<void> show(BuildContext context, SyncReport report) =>
      _present(context, _noticeOf(report));

  /// 「测试连接」这类不是同步结果的报错，共用同一套翻译。
  static Future<void> showError(
    BuildContext context,
    Object error, {
    String title = '操作没有完成',
  }) =>
      _present(context, _failure('$error', fallbackTitle: title));

  // ------------------------------------------------------------ 弹窗本体

  static Future<void> _present(BuildContext context, _Notice notice) {
    final scheme = Theme.of(context).colorScheme;
    return KazumiDialog.show<void>(
      builder: (context) => AlertDialog(
        icon: Icon(notice.icon, color: notice.colorOf(scheme)),
        title: Text(notice.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(notice.summary),
            // 失败时把「这一轮到底发了几个请求」摆出来：
            // 坚果云免费版是 600 次 / 30 分钟，一次同步只有十来个，
            // 有这行数字就能当场判断是不是我们自己撞的。
            if (notice.showRequests &&
                KanfanSync.instance.lastRequestCount > 0) ...[
              const SizedBox(height: 8),
              Text(
                '本轮共发出 ${KanfanSync.instance.lastRequestCount} 个请求',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.outline,
                    ),
              ),
            ],
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 文案翻译

  static _Notice _noticeOf(SyncReport report) {
    switch (report.outcome) {
      case SyncOutcome.notConfigured:
        return const _Notice(
          title: '还没连上云端',
          summary: '这台设备还没填 WebDAV 地址。',
          icon: Icons.cloud_off_rounded,
          tone: _Tone.warning,
        );

      case SyncOutcome.upToDate:
        if (report.message.contains('都还没有数据')) {
          return const _Notice(
            title: '还没有数据',
            summary: '云端和本机都是空的。',
            icon: Icons.inbox_rounded,
          );
        }
        return const _Notice(
          title: '已是最新',
          summary: '一个字节都没传。',
          icon: Icons.check_circle_rounded,
          tone: _Tone.success,
        );

      case SyncOutcome.pushedOnly:
        return _Notice(
          title: '已上传到云端',
          summary: _moved(report),
          icon: Icons.cloud_upload_rounded,
          tone: _Tone.success,
        );

      case SyncOutcome.pulledOnly:
        return _Notice(
          title: '已从云端更新',
          summary: _moved(report),
          icon: Icons.cloud_download_rounded,
          tone: _Tone.success,
        );

      case SyncOutcome.merged:
        final parts = <String>['并入 ${report.remoteChanged} 条改动'];
        if (report.imagesDown > 0) parts.add('补下 ${report.imagesDown} 张图');
        return _Notice(
          title: '已合并云端的改动',
          summary: parts.join(' · '),
          icon: Icons.merge_type_rounded,
          tone: _Tone.success,
        );

      case SyncOutcome.skipped:
        // 启动自动同步「只拉不推」被跳过，和「两边都改过、先不同步」是两回事。
        if (report.message.contains('手动点')) {
          return const _Notice(
            title: '这次没有同步',
            summary: '自动同步只拉不推，本机还有没传的改动。',
            icon: Icons.sync_disabled_rounded,
          );
        }
        return const _Notice(
          title: '这次先不同步',
          summary: '云端和本机都改过，两边都没动。',
          icon: Icons.sync_problem_rounded,
          tone: _Tone.warning,
        );

      case SyncOutcome.failed:
        return _failure(report.message);
    }
  }

  /// 摘要里那句「搬了多少东西」。
  static String _moved(SyncReport report) {
    final parts = <String>[];
    if (report.records > 0) parts.add('${report.records} 条记录');
    if (report.imagesUp > 0) parts.add('上传 ${report.imagesUp} 张图');
    if (report.imagesDown > 0) parts.add('补下 ${report.imagesDown} 张图');
    return parts.isEmpty ? '数据已经对齐。' : parts.join(' · ');
  }

  /// 失败原因 → 一行结论。
  static _Notice _failure(
    String raw, {
    String fallbackTitle = '同步没有完成',
  }) {
    final text = raw.toLowerCase();

    if (text.contains('503') ||
        text.contains('too many') ||
        text.contains('blocked temporarily') ||
        text.contains('service unavailable') ||
        text.contains('云端暂时拒绝了请求') ||
        text.contains('请求太多')) {
      return const _Notice(
        title: '云端暂时拒绝了请求',
        summary: '服务端说这段时间请求太多，这次什么都没传。',
        icon: Icons.hourglass_disabled_rounded,
        tone: _Tone.warning,
        showRequests: true,
      );
    }

    if (text.contains('401') ||
        text.contains('unauthorized') ||
        text.contains('403') ||
        text.contains('forbidden') ||
        text.contains('认证')) {
      return const _Notice(
        title: '登录被拒绝',
        summary: '服务器不接受这组账号密码。',
        icon: Icons.lock_rounded,
        tone: _Tone.danger,
        showRequests: true,
      );
    }

    if (text.contains('已阻止上传')) {
      return _Notice(
        title: '已阻止这次上传',
        summary: '本机条数不到云端四成，为免误清云端这次没传。',
        icon: Icons.shield_outlined,
        tone: _Tone.warning,
      );
    }

    if (text.contains('socket') ||
        text.contains('timeout') ||
        text.contains('timed out') ||
        text.contains('connection') ||
        text.contains('dns') ||
        text.contains('handshake') ||
        text.contains('连不上')) {
      return const _Notice(
        title: '连不上服务器',
        summary: '网络这一层就没过去，什么都没读写。',
        icon: Icons.wifi_off_rounded,
        tone: _Tone.danger,
        showRequests: true,
      );
    }

    return _Notice(
      title: fallbackTitle,
      summary: _tidy(raw),
      icon: Icons.error_outline_rounded,
      tone: _Tone.danger,
      showRequests: true,
    );
  }

  /// 把 Dio / 平台原始报错里的噪音去掉，留最后一段人话。
  static String _tidy(String raw) {
    var text = raw.trim();
    for (final noise in const [
      'DioException',
      '[bad response]',
      '[connection error]',
      'null Error:',
      'Exception:',
    ]) {
      text = text.replaceAll(noise, '');
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    text = text.replaceAll(RegExp(r'^[:：,\s]+'), '');
    if (text.isEmpty) return '原因没读到，服务端没有给出说明。';
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }
}

enum _Tone { success, info, warning, danger }

class _Notice {
  const _Notice({
    required this.title,
    required this.summary,
    required this.icon,
    this.tone = _Tone.info,
    this.showRequests = false,
  });

  final String title;
  final String summary;
  final IconData icon;
  final _Tone tone;

  /// 是否在弹窗底部显示「本轮共发出 N 个请求」。只在失败时打开。
  final bool showRequests;

  Color colorOf(ColorScheme scheme) => switch (tone) {
        _Tone.success => scheme.primary,
        _Tone.info => scheme.primary,
        _Tone.warning => scheme.tertiary,
        _Tone.danger => scheme.error,
      };
}
