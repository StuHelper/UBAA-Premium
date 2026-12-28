import 'package:ubaa_app/domain.dart';
import 'package:ubaa_bindings/ubaa_bindings.dart'
    show BridgeClient, BridgeError;

import '../bridge_exceptions.dart';

final class LiveCampusCardService implements CampusCardService {
  const LiveCampusCardService(this._client);

  final BridgeClient _client;

  @override
  Future<int> balance() => _client.campusCardBalance();

  @override
  Future<List<String>> wallets() => _client.campusCardWallets();

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) async {
    try {
      return await _client.campusCardRecharge(cents: cents, wallet: wallet);
    } on BridgeError {
      // SessionServices 统一处理 Core 返回的错误码和安全诊断。
      rethrow;
    } on Object catch (_, stack) {
      // 付款调用已交给原生端，桥接异常不能推断扣款失败。
      Error.throwWithStackTrace(
        const BackendException(
          UbaaErrorCode.outcomeUnknown,
          resolvedRoute: ConnectionMode.direct,
        ),
        stack,
      );
    }
  }
}
