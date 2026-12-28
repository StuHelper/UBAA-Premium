import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/ubaa_app.dart';
import 'package:ubaa_test_support/ubaa_test_support.dart';

class _Client extends FakeBridgeSessionClient {
  @override
  final _Card campusCard = _Card();
}

class _Card implements CampusCardService {
  List<String> available = ['icbc'];
  final payment = Completer<CampusCardPayment>();
  final started = Completer<void>();
  int writes = 0;

  @override
  Future<int> balance() async => 99;

  Completer<List<String>>? pendingWallets;

  @override
  Future<List<String>> wallets() async => pendingWallets?.future ?? available;

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) {
    writes++;
    if (!started.isCompleted) started.complete();
    return payment.future;
  }
}

void main() {
  late _Client client;
  late AppSession session;
  late CampusCardService card;
  setUp(() async {
    client = _Client();
    session = AppSession(
      configDir: '/tmp/ubaa-fixture-card',
      localAccountStore: MemoryLocalAccountStore(
        initialAccount: const LocalAccount(
          id: 'fixture',
          username: 'fixture-user',
        ),
      ),
      bridge: FakeBridgeAdapter(accountClientFactory: (_, _) => client),
    );
    addTearDown(session.dispose);
    await session.bootstrap(triggerStartupRevalidation: false);
    card = session.current.campusCard!;
  });

  Matcher issue(UbaaErrorCode code) =>
      isA<UiError>().having((e) => e.code, 'code', code);

  test('重复获取的服务保持同一账号范围，失效钱包与退出后的旧回调都不得建单', () async {
    expect(session.current.campusCard, same(card));
    expect(await card.balance(), 99);
    client.campusCard.available = ['ccb'];
    await expectLater(
      card.recharge(100, 'icbc'),
      throwsA(issue(UbaaErrorCode.businessUnavailable)),
    );
    await session.logout();
    await expectLater(
      card.recharge(100, 'ccb'),
      throwsA(issue(UbaaErrorCode.operationConflict)),
    );
    expect(client.campusCard.writes, 0);
    expect(session.authenticated, isNull);
  });

  test('读取钱包期间退出，迟到的钱包列表不能触发付款', () async {
    final wallets = client.campusCard.pendingWallets =
        Completer<List<String>>();
    final pending = card.recharge(100, 'icbc');
    await session.logout();
    wallets.complete(['icbc']);
    await expectLater(pending, throwsA(issue(UbaaErrorCode.operationConflict)));
    expect(client.campusCard.writes, 0);
  });

  test('付款回执未知时保留核对状态，不重发也不记录支付参数', () async {
    const bank = 'fixture-wallet';
    client.campusCard.available = [bank];
    final pending = card.recharge(12345, bank);
    await client.campusCard.started.future;
    client.campusCard.payment.completeError(
      const BackendException(
        UbaaErrorCode.outcomeUnknown,
        detail: 'fixture-wallet private-transaction',
      ),
    );
    await expectLater(pending, throwsA(issue(UbaaErrorCode.outcomeUnknown)));
    expect(client.campusCard.writes, 1);
    final report = session.diagnostics.exportText();
    expect(report, isNot(contains(bank)));
    expect(report, isNot(contains('private-transaction')));
  });

  test('付款中拒绝并发请求，退出后迟到结果只能提示核对', () async {
    final pending = card.recharge(100, 'icbc');
    await client.campusCard.started.future;
    await expectLater(
      card.recharge(100, 'icbc'),
      throwsA(issue(UbaaErrorCode.operationConflict)),
    );
    final closing = session.logout();
    client.campusCard.payment.complete(CampusCardPayment.paid);
    await expectLater(pending, throwsA(issue(UbaaErrorCode.outcomeUnknown)));
    await closing;
    expect(client.campusCard.writes, 1);
  });
}
