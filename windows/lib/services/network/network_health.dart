/// ECH 通道的短期健康度，供「自动」档做降级判断。
///
/// 封锁是间歇的：一次发作往往持续几十秒到几分钟。连续失败达到阈值后把 ECH
/// 标记为冷却中，这期间自动档直接走镜像、不再让每个请求都先罚站等超时；冷却
/// 到期后自动放行探测，成功一次立刻清零。
class NetworkHealth {
  NetworkHealth._();

  static const _failureThreshold = 2;
  static const _cooldown = Duration(minutes: 5);

  static int _failures = 0;
  static DateTime? _downUntil;

  static bool get echCoolingDown {
    final until = _downUntil;
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _downUntil = null;
    _failures = 0;
    return false;
  }

  static void reportEchSuccess() {
    _failures = 0;
    _downUntil = null;
  }

  static void reportEchFailure() {
    _failures++;
    if (_failures < _failureThreshold) return;
    _failures = 0;
    _downUntil = DateTime.now().add(_cooldown);
  }

  /// 切换通道后调用，避免上一条路的失败记录影响新选择。
  static void reset() {
    _failures = 0;
    _downUntil = null;
  }
}
