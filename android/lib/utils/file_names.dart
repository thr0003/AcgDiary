/// 文件名工具：取路径最后一段，**与运行平台无关**。
///
/// 刻意不用 `p.basename`：它按运行平台的风格切分，Android（POSIX）只认 `/`，
/// 拿到 Windows 写下的 `C:\Users\...\a.jpg` 会整串返回，于是同一张图在两端
/// 被算成两个不同的名字 —— 同步的「缺哪张图」判断就全错了。
///
/// 这里两种分隔符都切，结果只取决于字符串本身，与在哪台机器上跑无关。
String baseNameOf(String path) {
  final text = path.trim();
  if (text.isEmpty) return '';
  for (var i = text.length - 1; i >= 0; i--) {
    final ch = text.codeUnitAt(i);
    if (ch == 0x2F || ch == 0x5C) {
      // '/' 或 '\'
      return text.substring(i + 1);
    }
  }
  return text;
}
