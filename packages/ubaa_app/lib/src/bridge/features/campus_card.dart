import 'package:ubaa_bindings/ubaa_bindings.dart';
import 'package:ubaa_domain/ubaa_domain.dart';

import '../../controller/error_mapper.dart' show UbaaErrorMapper;
import '../support/mapping.dart' show bridgeMapError;

final class LiveCampusCardService implements CampusCardService {
  const LiveCampusCardService(this._client);
  final BridgeClient _client;

  Future<T> _run<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on BridgeError catch (error, stack) {
      final mapped = UbaaErrorMapper.fromException(bridgeMapError(error));
      Error.throwWithStackTrace(
        UiError(
          code: mapped.code,
          title: '校园卡充值',
          message: error.message,
          kind: mapped.kind,
          resolvedRoute: mapped.resolvedRoute,
          retryable: false,
        ),
        stack,
      );
    }
  }

  @override
  Future<int> balance() => _run(_client.campusCardBalance);

  @override
  Future<List<String>> wallets() => _run(_client.campusCardWallets);

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) =>
      _run(() async {
        return switch (await _client.campusCardRecharge(
          cents: cents,
          wallet: wallet,
        )) {
          BridgeCampusCardPayment.paid => CampusCardPayment.paid,
          BridgeCampusCardPayment.syncing => CampusCardPayment.syncing,
          BridgeCampusCardPayment.needsReview => throw const UiError(
            code: UbaaErrorCode.outcomeUnknown,
            title: '请核对充值结果',
            message: '充值结果待核对。请先查看航财通交费记录，避免重复付款。',
          ),
        };
      });
}
