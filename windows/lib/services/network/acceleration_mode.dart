abstract interface class AccelerationMode implements Enum {
  String get label;

  /// 档位下方的说明；只有会让人踩坑的档位才需要，其余返回 null。
  String? get description;
}
