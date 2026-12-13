import 'package:flutter/material.dart';

import 'package:acg_diary/bean/dialog/dialog.dart';
import 'package:acg_diary/services/sync/kanfan_sync.dart';

/// 「云端和本地都有改动」时让用户选一次。
///
/// 串行使用（一次只开一台设备）基本碰不到；真碰到了就说明上次的改动没传上去。
/// 三个选项对应三件事：以云端为准 = 整份替换本地；以本地为准 = 覆盖云端；
/// 这次先不同步 = 什么都不做，下次再问。
class SyncConflictDialog {
  SyncConflictDialog._();

  static Future<SyncConflictChoice> ask(SyncConflict conflict) async {
    final result = await KazumiDialog.show<SyncConflictChoice>(
      clickMaskDismiss: false,
      builder: (context) => AlertDialog(
        icon: Icon(
          Icons.sync_problem_rounded,
          color: Theme.of(context).colorScheme.error,
        ),
        title: const Text('云端和本地都有改动'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '云端：${conflict.remoteCount} 条'
              '${_metaLine(conflict)}',
            ),
            const SizedBox(height: 4),
            Text('本地：${conflict.localCount} 条（有未上传的改动）'),
            if (conflict.hasDetail) ...[
              const SizedBox(height: 6),
              Text(
                conflict.hasBaseline
                    ? '本机有 ${conflict.localChanges} 处改动还没上传，'
                          '云端有 ${conflict.remoteChanges} 处改动'
                          '${conflict.clashCount > 0 ? '（其中 ${conflict.clashCount} 处改在同一字段）' : ''}'
                    : '两边逐条比对出 ${conflict.diffCount} 处不同'
                          '（本机还没有同步基线，只能对比现值）',
              ),
            ],
            const SizedBox(height: 12),
            Text(
              conflict.hasDetail
                  ? '选哪边为准，另一边的改动会被覆盖。'
                      '本机没上传的改动清单见「设置 → 存储与日志 → 同步冲突记录」。'
                  : '选哪边为准，另一边的改动会被覆盖。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(SyncConflictChoice.skip),
            child: const Text('这次先不同步'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(SyncConflictChoice.cloud),
            child: const Text('以云端为准'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(SyncConflictChoice.local),
            child: const Text('以本地为准'),
          ),
        ],
      ),
    );
    return result ?? SyncConflictChoice.skip;
  }

  static String _metaLine(SyncConflict conflict) {
    final parts = <String>[];
    if (conflict.remoteUpdatedAt > 0) {
      parts.add(_formatTime(conflict.remoteUpdatedAt));
    }
    if (conflict.remoteDevice.isNotEmpty) {
      parts.add('设备 ${conflict.remoteDevice}');
    }
    if (parts.isEmpty) return '';
    return '（${parts.join('，')}）';
  }

  static String _formatTime(int milliseconds) {
    final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.month}-${time.day} ${two(time.hour)}:${two(time.minute)}';
  }
}
