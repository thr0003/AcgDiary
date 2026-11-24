import 'dart:io';

import 'package:acg_diary/services/logging/logger.dart';

/// 桌面通知（目前只在 Windows 上有实现）。
///
/// 走系统自带的 Toast：用 PowerShell 调 WinRT 的 ToastNotificationManager，
/// 不引入新的原生插件，避免破坏本机钉住的构建链。
/// 通知失败只记日志，不影响应用其它部分。
class DesktopNotification {
  DesktopNotification._();

  static Future<bool> show({
    required String title,
    required String body,
  }) async {
    if (!Platform.isWindows) return false;
    final xml = _buildToastXml(title, body);
    final script =
        '''
\$ErrorActionPreference = 'Stop'
try {
  [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
  \$xmlDoc = New-Object Windows.Data.Xml.Dom.XmlDocument
  \$xmlDoc.LoadXml('${_escapeForPowerShell(xml)}')
  \$toast = New-Object Windows.UI.Notifications.ToastNotification \$xmlDoc
  [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('AcgDiary').Show(\$toast)
  Write-Output 'OK'
} catch {
  Write-Output ('ERR:' + \$_.Exception.Message)
  exit 1
}
''';

    File? temp;
    try {
      final path =
          '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'acgdiary_toast_${DateTime.now().microsecondsSinceEpoch}.ps1';
      temp = File(path);
      // PowerShell 5.1 只认带 BOM 的 UTF-8，否则中文会乱码。
      await temp.writeAsString('\uFEFF$script', flush: true);
      final result = await Process.run(
        'powershell',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          path,
        ],
        stdoutEncoding: const SystemEncoding(),
        stderrEncoding: const SystemEncoding(),
      ).timeout(const Duration(seconds: 12));
      final out = '${result.stdout}'.trim();
      if (result.exitCode == 0 && out.contains('OK')) {
        return true;
      }
      KazumiLogger().w('Reminder: 弹通知失败 $out ${result.stderr}');
      return false;
    } catch (e) {
      KazumiLogger().w('Reminder: 弹通知异常', error: e);
      return false;
    } finally {
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {
        // 删不掉就留着，系统临时目录会自己清。
      }
    }
  }

  static String _buildToastXml(String title, String body) {
    final safeTitle = _escapeXml(title);
    final safeBody = _escapeXml(body);
    return '<toast><visual><binding template="ToastGeneric">'
        '<text>$safeTitle</text><text>$safeBody</text>'
        '</binding></visual></toast>';
  }

  static String _escapeXml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  /// 放进 PowerShell 单引号字符串里，单引号要双写。
  static String _escapeForPowerShell(String value) =>
      value.replaceAll("'", "''");
}
