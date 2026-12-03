/// 页面浏览位置的「内存记忆」：进程没退出，切走再回来就能回到原地。
///
/// 为什么需要：底部 tab 走的是 Modular 的 `RouterOutlet`，切 tab 时 outlet 的
/// seed URI 变了，会把旧 module 的子栈整个 `_clear()` 掉
/// （见 flutter_modular `src/navigation/outlet.dart` 的 `didChangeDependencies`），
/// 页面 State 连同 ScrollController 一起销毁，滚动位置于是回到 0。
///
/// 只存在内存里，**不落盘**：退出程序即清空。用户要的就是「只要程序没关闭」。
class PageMemory {
  PageMemory._();

  static final Map<String, Object> _values = {};

  static T? read<T>(String key) {
    final value = _values[key];
    return value is T ? value : null;
  }

  static void write(String key, Object? value) {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  /// 读一个滚动偏移。负数 / NaN / 无穷一律当没记过（别把 0 也当记录，
  /// 那只是「本来就在顶部」，恢复它没意义）。
  static double? readOffset(String key) {
    final value = _values[key];
    if (value is! double || !value.isFinite || value <= 0) return null;
    return value;
  }

  static void writeOffset(String key, double? offset) {
    write(key, offset);
  }
}
