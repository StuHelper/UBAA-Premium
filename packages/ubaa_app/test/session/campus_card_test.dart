import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/ubaa_app.dart';
import 'package:ubaa_domain/ubaa_domain.dart';
import 'package:ubaa_platform/ubaa_platform.dart';
import 'package:ubaa_test_support/ubaa_test_support.dart';

class _Client extends FakeBridgeSessionClient implements CampusCardProvider {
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

  @override
  Future<List<String>> wallets() async => available;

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
    card = session.campusCard!;
  });

  Matcher issue(UbaaErrorCode code) =>
      isA<UiError>().having((e) => e.code, 'code', code);

  test('重复获取的服务保持同一账号范围，失效钱包与退出后的旧回调都不得建单', () async {
    expect(session.campusCard, same(card));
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
    expect(session.campusCard, isNull);
  });

  test('付款中拒绝并发请求，退出后迟到结果只能提示核对', () async {
    final pending = card.recharge(100, 'icbc');
    await client.campusCard.started.future;
    await expectLater(
      card.recharge(100, 'icbc'),
      throwsA(issue(UbaaErrorCode.operationConflict)),
    );
    await session.logout();
    client.campusCard.payment.complete(CampusCardPayment.paid);
    await expectLater(pending, throwsA(issue(UbaaErrorCode.outcomeUnknown)));
    expect(client.campusCard.writes, 1);
  });
}
