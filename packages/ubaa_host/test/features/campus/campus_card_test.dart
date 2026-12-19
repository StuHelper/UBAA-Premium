import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/ubaa_app.dart' show BackendException;
import 'package:ubaa_domain/ubaa_domain.dart';
import 'package:ubaa_platform/ubaa_platform.dart';
import 'package:ubaa_test_support/ubaa_test_support.dart';
import 'package:ubaa_ui/ubaa_ui.dart';

import '../../support/host_harness.dart';

class _CardClient extends FakeBridgeSessionClient
    implements CampusCardProvider, CampusCardService {
  @override
  CampusCardService get campusCard => this;
  int payments = 0;

  @override
  Future<int> balance() async => 2345;

  @override
  Future<List<String>> wallets() async => ['icbc'];

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) async {
    payments++;
    return CampusCardPayment.paid;
  }
}

void main() {
  testWidgets('宿主只给当前账号提供校园卡入口，进入页面与保存偏好都不付款', (tester) async {
    final client = _CardClient()..savedSession = true;
    await tester.pumpWidget(
      buildTestHost(
        backend: FakeBridgeAdapter(
          openClientFactory: () => client,
          accountClientFactory: (_, _) => client,
        ),
        localAccountStore: MemoryLocalAccountStore(
          initialAccount: const LocalAccount(
            id: 'fixture-card',
            username: 'fixture-user',
          ),
        ),
        credentialVault: MemoryCredentialVault(),
        initialDestination: UiDestination.campus,
      ),
    );
    await tester.pumpAndSettle();
    final shell = tester.widget<UbaaMainShell>(find.byType(UbaaMainShell));
    expect(shell.campus.campusCardService, isNotNull);
    expect(await shell.campus.onReadCampusCardSettings!(), isNull);
    const settings = CampusCardSettings(
      wallet: 'icbc',
      thresholdCents: 800,
      rechargeCents: 1000,
    );
    await shell.campus.onSaveCampusCardSettings!(settings);
    expect(
      (await shell.campus.onReadCampusCardSettings!())?.encode(),
      settings.encode(),
    );
    await tester.tap(find.text('校园卡充值'));
    await tester.pumpAndSettle();
    expect(find.text('¥23.45'), findsOneWidget);
    expect(client.payments, 0);
    await tester.runAsync(shell.session.onLogout);
    await tester.pumpAndSettle();
    await expectLater(
      shell.campus.onReadCampusCardSettings!(),
      throwsA(isA<BackendException>()),
    );
    await expectLater(
      shell.campus.onSaveCampusCardSettings!(settings),
      throwsA(isA<BackendException>()),
    );
    expect(client.payments, 0);
    await tester.pumpWidget(const SizedBox());
  });
}
