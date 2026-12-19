import 'package:ubaa_domain/ubaa_domain.dart';

/// 与已登录账号一起销毁，读操作可以由 Core 恢复，付款只提交一次。
final class ScopedCampusCardService implements CampusCardService {
  ScopedCampusCardService(this._delegate, this._current);
  final CampusCardService _delegate;
  final bool Function() _current;
  bool _paying = false;

  void _check() {
    if (!_current()) {
      throw const UiError(
        code: UbaaErrorCode.operationConflict,
        title: '登录状态已变化',
        message: '请重新打开校园卡充值',
      );
    }
  }

  Future<T> _read<T>(Future<T> Function() load) async {
    _check();
    final result = await load();
    _check();
    return result;
  }

  @override
  Future<int> balance() => _read(_delegate.balance);

  @override
  Future<List<String>> wallets() => _read(_delegate.wallets);

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) async {
    _check();
    if (_paying) {
      throw const UiError(
        code: UbaaErrorCode.operationConflict,
        title: '正在充值',
        message: '请等待上一笔充值完成',
      );
    }
    _paying = true;
    try {
      final available = await wallets();
      _check();
      if (!available.contains(wallet)) {
        throw const UiError(
          code: UbaaErrorCode.businessUnavailable,
          title: '钱包不可用',
          message: '选中的数币钱包已不可用，请重新选择',
        );
      }
      final outcome = await _delegate.recharge(cents, wallet);
      if (!_current()) {
        throw const UiError(
          code: UbaaErrorCode.outcomeUnknown,
          title: '请核对充值结果',
          message: '账号已变化，请先在原账号的航财通交费记录核对',
        );
      }
      return outcome;
    } finally {
      _paying = false;
    }
  }
}
