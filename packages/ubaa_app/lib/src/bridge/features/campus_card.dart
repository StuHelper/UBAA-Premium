import 'package:ubaa_app/domain.dart';
import 'package:ubaa_bindings/ubaa_bindings.dart'
    show BridgeClient, BridgeError;

import '../bridge_exceptions.dart';
import '../live_bridge_mappers.dart' show throwMappedBridgeError;

final class LiveCampusCardService implements CampusCardService {
  const LiveCampusCardService(this._client);

  final BridgeClient _client;

  Future<T> _call<T>(Future<T> Function() call, {bool payment = false}) async {
    try {
      return await call();
    } on Object catch (error, stack) {
      if (payment && error is! BridgeError) {
        // 付款已交给原生端。桥接中断时不能断定请求是否送达，也无法推断实际路线。
        Error.throwWithStackTrace(
          const BackendException(
            UbaaErrorCode.outcomeUnknown,
            kind: UbaaErrorKind.upstream,
            retryable: false,
          ),
          stack,
        );
      }
      throwMappedBridgeError(error, stack);
    }
  }

  @override
  Future<CampusCardPayCode> payCode() => _call(_client.campusCardPayCode);

  @override
  Future<CampusCardTrades> trades({required int days, required int page}) =>
      _call(() => _client.campusCardTrades(days: days, page: page));

  @override
  Future<int> balance() => _call(_client.campusCardBalance);

  @override
  Future<List<String>> wallets() => _call(_client.campusCardWallets);

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) => _call(
    () => _client.campusCardRecharge(cents: cents, wallet: wallet),
    payment: true,
  );
}
