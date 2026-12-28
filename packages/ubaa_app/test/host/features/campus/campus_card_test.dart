import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/ubaa_app.dart';
import 'package:ubaa_test_support/ubaa_test_support.dart';

import '../../support/host_harness.dart';

class _CardClient extends FakeBridgeSessionClient implements CampusCardService {
  @override
  CampusCardService get campusCard => this;
  int payments = 0;
  CampusCardPayment result = CampusCardPayment.paid;
  UbaaErrorCode? failure;
  Future<void> Function()? beforePayment;

  @override
  Future<int> balance() async => 2345;

  @override
  Future<List<String>> wallets() async => ['icbc'];

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) async {
    payments++;
    await beforePayment?.call();
    if (failure case final code?) throw BackendException(code);
    return result;
  }
}

final class _Preferences implements PreferenceValues {
  final values = acceptedPrivacyPreferences();
  final markers = <String>[];
  String? fail;
  bool failOnRead = true;
  void _check(String key) {
    if (fail != null && key.contains(fail!)) {
      throw StateError('fixture-private');
    }
  }

  Completer<void>? readGate;

  @override
  Future<String?> read(String key) async {
    if (key.contains('.campus-card-review.')) await readGate?.future;
    if (failOnRead) _check(key);
    return values.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    _check(key);
    if (key.contains('.campus-card-review.')) markers.add(value);
    await values.write(key, value);
  }

  @override
  Future<void> remove(String key) async {
    _check(key);
    await values.remove(key);
  }
}

const _settings = CampusCardSettings(
  wallet: 'icbc',
  thresholdCents: 800,
  rechargeCents: 1000,
);

Future<UbaaMainShell> _mount(
  WidgetTester tester,
  _CardClient client, {
  PreferenceValues? preferences,
  LocalDiagnostics? diagnostics,
  UiDestination destination = UiDestination.campus,
}) async {
  tester.view.physicalSize = const Size(430, 1050);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    buildTestHost(
      key: UniqueKey(),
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
      initialDestination: destination,
      preferenceValues: preferences,
      startupDiagnostics: diagnostics,
    ),
  );
  await tester.pumpAndSettle();
  return tester.widget<UbaaMainShell>(find.byType(UbaaMainShell));
}

Future<void> _payFromDetail(WidgetTester tester) async {
  await tester.tap(find.text('校园卡充值'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('campus-card-pay')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
  await tester.pumpAndSettle();
}

Future<void> _confirmReview(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(OutlinedButton, '已核对交费记录'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, '已核对'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('宿主只给当前账号提供校园卡入口，进入页面与保存偏好都不付款', (tester) async {
    final client = _CardClient()..savedSession = true;
    final shell = await _mount(tester, client);
    expect(shell.host.campusCardService, isNotNull);
    expect(await shell.host.readCampusCardSettings(), isNull);
    await shell.host.saveCampusCardSettings(_settings);
    expect(
      (await shell.host.readCampusCardSettings())?.encode(),
      _settings.encode(),
    );
    await tester.tap(find.text('校园卡充值'));
    await tester.pumpAndSettle();
    expect(find.text('¥23.45'), findsOneWidget);
    expect(client.payments, 0);
    await pumpHostLogout(tester, shell.host.logout);
    await tester.pumpAndSettle();
    await expectLater(
      shell.host.readCampusCardSettings(),
      throwsA(isA<BackendException>()),
    );
    await expectLater(
      shell.host.saveCampusCardSettings(_settings),
      throwsA(isA<BackendException>()),
    );
    expect(client.payments, 0);
    await tester.pumpWidget(const SizedBox());
  });

  for (final unknown in [false, true]) {
    testWidgets('${unknown ? "结果未知" : "已支付待同步"}时，普通退出后重建宿主仍须核对才能付款', (
      tester,
    ) async {
      final prefs = _Preferences();
      final first = _CardClient()
        ..result = CampusCardPayment.syncing
        ..failure = unknown ? UbaaErrorCode.outcomeUnknown : null;
      final shell = await _mount(tester, first, preferences: prefs);
      bool? pendingAtSubmit;
      first.beforePayment = () async {
        pendingAtSubmit = await shell.host.readCampusCardReview();
      };
      await _payFromDetail(tester);
      expect(first.payments, 1);
      expect(pendingAtSubmit, isTrue);
      expect(prefs.markers, ['true']);
      expect(await shell.host.readCampusCardReview(), isTrue);
      await pumpHostLogout(tester, shell.host.logout);
      await tester.pumpAndSettle();
      final next = _CardClient();
      final reopened = await _mount(tester, next, preferences: prefs);
      await tester.tap(find.text('校园卡充值'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('campus-card-pay')), findsNothing);
      expect(next.payments, 0);
      await _confirmReview(tester);
      expect(await reopened.host.readCampusCardReview(), isFalse);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('campus-card-pay')))
            .onPressed,
        isNotNull,
      );
      expect(next.payments, 0);
    });
  }

  testWidgets('标记恢复完成前禁止付款，确定拒绝后自动清除标记', (tester) async {
    final prefs = _Preferences()..readGate = Completer();
    final client = _CardClient()..failure = UbaaErrorCode.businessRejected;
    final shell = await _mount(tester, client, preferences: prefs);
    await tester.tap(find.text('校园卡充值'));
    await tester.pumpAndSettle();
    final pay = find.byKey(const ValueKey('campus-card-pay'));
    expect(tester.widget<FilledButton>(pay).onPressed, isNull);
    prefs.readGate!.complete();
    await tester.pumpAndSettle();
    await tester.tap(pay);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
    await tester.pumpAndSettle();
    expect(client.payments, 1);
    expect(prefs.markers, ['true']);
    expect(await shell.host.readCampusCardReview(), isFalse);
    expect(tester.widget<FilledButton>(pay).onPressed, isNotNull);
  });

  testWidgets('启动时读取标记失败，已配置的首页和详情均禁止付款，明确核对后恢复', (tester) async {
    final prefs = _Preferences()..fail = '.campus-card-review.';
    final card = CampusCardSettingsStore(scope: 'synthetic', values: prefs);
    await card.write('fixture-user', _settings);
    final client = _CardClient();
    await _mount(
      tester,
      client,
      preferences: prefs,
      destination: UiDestination.home,
    );
    expect(find.widgetWithText(FilledButton, '充值 ¥10'), findsNothing);
    expect(find.textContaining('无法读取上次充值状态'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '查看'));
    await tester.pumpAndSettle();
    final pay = find.byKey(const ValueKey('campus-card-pay'));
    expect(pay, findsNothing);
    expect(find.text('错误详情'), findsOneWidget);
    prefs.fail = null;
    await _confirmReview(tester);
    expect(tester.widget<FilledButton>(pay).onPressed, isNotNull);
    expect(client.payments, 0);
  });

  testWidgets('标记写入或清除失败时停止付款，保留已支付回执并允许核对后恢复', (tester) async {
    final prefs = _Preferences();
    final client = _CardClient();
    final log = LocalDiagnostics();
    final shell = await _mount(
      tester,
      client,
      preferences: prefs,
      diagnostics: log,
    );
    prefs
      ..failOnRead = false
      ..fail = '.campus-card-review.';
    await _payFromDetail(tester);
    expect(client.payments, 0);
    expect(find.textContaining('本次未发起付款'), findsOneWidget);
    expect(find.text('错误详情'), findsOneWidget);
    expect(log.records.last.operation, DiagnosticOperation.campusCardReview);
    await _confirmReview(tester);
    expect(find.textContaining('未能清除核对标记'), findsOneWidget);
    expect(find.byKey(const ValueKey('campus-card-pay')), findsNothing);
    prefs.fail = null;
    await _confirmReview(tester);
    client.beforePayment = () async => prefs.fail = '.campus-card-review.';
    await tester.tap(find.byKey(const ValueKey('campus-card-pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
    await tester.pumpAndSettle();
    expect(client.payments, 1);
    expect(find.textContaining('已支付 ¥50.00。 未能清除核对标记'), findsOneWidget);
    await _confirmReview(tester);
    expect(find.textContaining('已支付 ¥50.00。'), findsOneWidget);
    prefs.fail = null;
    expect(await shell.host.readCampusCardReview(), isTrue);
    await _confirmReview(tester);
    expect(await shell.host.readCampusCardReview(), isFalse);
    expect(log.exportText(), isNot(contains('fixture-private')));
  });

  testWidgets('设置和核对状态读写失败均返回本机诊断编号，退出后旧回调不记入诊断', (tester) async {
    final prefs = _Preferences();
    final log = LocalDiagnostics();
    final shell = await _mount(
      tester,
      _CardClient(),
      preferences: prefs,
      diagnostics: log,
    );
    final host = shell.host;
    Future<void> verify(
      Future<void> Function() call,
      DiagnosticOperation op,
    ) async {
      final before = log.records.length;
      try {
        await call();
        fail('应返回诊断错误');
      } on UiError catch (error) {
        expect(log.records, hasLength(before + 1));
        expect(log.records.last.operation, op);
        expect(error.issueId, log.records.last.issueId);
      }
    }

    prefs.fail = '.campus-card.';
    await verify(
      host.readCampusCardSettings,
      DiagnosticOperation.campusCardSettings,
    );
    await verify(
      () => host.saveCampusCardSettings(_settings),
      DiagnosticOperation.campusCardSettings,
    );
    prefs.fail = '.campus-card-review.';
    await verify(
      host.readCampusCardReview,
      DiagnosticOperation.campusCardReview,
    );
    await verify(
      () => host.saveCampusCardReview(true),
      DiagnosticOperation.campusCardReview,
    );
    await verify(
      () => host.saveCampusCardReview(false),
      DiagnosticOperation.campusCardReview,
    );
    expect(log.exportText(), isNot(contains('fixture-private')));
    prefs.readGate = Completer();
    final lateRead = host.readCampusCardReview();
    await tester.pump();
    await pumpHostLogout(tester, host.logout);
    await tester.pumpAndSettle();
    final count = log.records.length;
    prefs.readGate!.complete();
    await expectLater(lateRead, throwsA(isA<BackendException>()));
    await expectLater(
      host.saveCampusCardReview(false),
      throwsA(isA<BackendException>()),
    );
    expect(log.records, hasLength(count));
  });

  testWidgets('宿主共享门户槽位刷新和失败会立即撤销首页旧按钮', (tester) async {
    final prefs = acceptedPrivacyPreferences();
    final client = _CardClient();
    final store = CampusCardSettingsStore(scope: 'synthetic', values: prefs);
    await store.write('fixture-user', _settings);
    CampusMetrics metrics(String value) => CampusMetrics(
      networkBalance: null,
      cardBalance: CampusMetricValue(
        CampusAmount(value: value, unit: '元'),
        fetchedAt: clock.now(),
      ),
      onlineCardCampus: CampusArea.beijing,
      unreadMail: null,
      borrowedBooks: null,
      cloudStorageRemaining: null,
    );
    client.remoteCoreData[CoreSlotId.campusMetrics] = metrics('2');
    final shell = await _mount(
      tester,
      client,
      preferences: prefs,
      destination: UiDestination.home,
    );
    final pay = find.widgetWithText(FilledButton, '充值 ¥10');
    final old = tester.widget<FilledButton>(pay).onPressed!;
    client.remoteCoreData[CoreSlotId.campusMetrics] = metrics('20');
    await tester.tap(find.byKey(const ValueKey('tab-我的')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tab-首页')));
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
    old();
    expect(client.payments, 0);
    client.remoteCoreData[CoreSlotId.campusMetrics] = metrics('3');
    await shell.host.campusAccountService!.metrics();
    await tester.pumpAndSettle();
    expect(pay, findsOneWidget);
    client.onFetchCoreSlot = (id, _, _) async =>
        throw const BackendException(UbaaErrorCode.timeout);
    await expectLater(
      shell.host.campusAccountService!.metrics(),
      throwsA(isA<UiError>()),
    );
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
    expect(client.payments, 0);
  });
}
