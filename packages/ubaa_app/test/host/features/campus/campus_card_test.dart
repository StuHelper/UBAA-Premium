import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/src/ui/features/campus_card/view.dart';
import 'package:ubaa_app/ubaa_app.dart';
import 'package:ubaa_test_support/ubaa_test_support.dart';

import '../../support/host_harness.dart';

class _CardClient extends FakeBridgeSessionClient implements CampusCardService {
  @override
  CampusCardService get campusCard => this;
  int payments = 0;
  int codeRequests = 0;

  @override
  Future<CampusCardPayCode> payCode() async {
    codeRequests++;
    throw const BackendException(UbaaErrorCode.businessUnavailable);
  }

  @override
  Future<CampusCardTrades> trades({
    required int days,
    required int page,
  }) async => const CampusCardTrades(items: [], hasMore: false);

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
  Completer<void>? settingsWriteGate;

  @override
  Future<String?> read(String key) async {
    if (key.contains('.campus-card-review.')) await readGate?.future;
    if (failOnRead) _check(key);
    return values.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    _check(key);
    if (key.contains('.campus-card.')) await settingsWriteGate?.future;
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

Future<void> _openRecharge(WidgetTester tester) async {
  await tester.tap(find.text('校园卡'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('充值'));
  await tester.pumpAndSettle();
}

Future<void> _payFromDetail(WidgetTester tester) async {
  await _openRecharge(tester);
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
  const channel = MethodChannel('cn.edu.ubaa/campus-card-biometrics');
  const protected = CampusCardSettings(
    wallet: 'icbc',
    thresholdCents: 800,
    rechargeCents: 1000,
    biometric: true,
  );

  test('支付设置区分未选择和明确关闭，拒绝损坏或冲突的免验证记录', () {
    expect(
      CampusCardSettings.decode(_settings.encode()).hasBiometricChoice,
      isFalse,
    );
    expect(
      CampusCardSettings.decode(
        _settings.copyWith(biometric: false).encode(),
      ).hasBiometricChoice,
      isTrue,
    );
    expect(CampusCardSettings.decode(_settings.encode()).hideBalance, isFalse);
    expect(CampusCardSettings.decode(protected.encode()).verifyPayCode, isTrue);
    expect(_settings.verifyPayCode, isFalse);
    for (final values in [
      {...protected.encode(), 'skipPayCodeBiometric': null},
      {..._settings.encode(), 'skipPayCodeBiometric': true},
      {..._settings.encode(), 'hideBalance': 'invalid'},
      {..._settings.encode(), 'biometric': 'invalid'},
      {..._settings.encode(), 'skipQuickBiometric': true, 'threshold': 0},
      {..._settings.encode()}..remove('biometric'),
    ]) {
      expect(() => CampusCardSettings.decode(values), throwsFormatException);
    }
  });

  testWidgets('窄屏首页付款码与 AI 助手并列，点按助手不会取码', (tester) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _CardClient();
    await tester.runAsync(() async {
      await tester.pumpWidget(
        buildTestHost(
          backend: FakeBridgeAdapter(
            openClientFactory: () => client,
            accountClientFactory: (_, _) => client,
          ),
          localAccountStore: await savedAccounts(),
        ),
      );
      final code = find.byTooltip('校园卡付款码');
      final assistant = find.byKey(const ValueKey('assistant-entry-home'));
      await pumpRecoveryUntil(tester, () => code.evaluate().isNotEmpty);
      expect(
        tester.getRect(code).right,
        lessThanOrEqualTo(tester.getRect(assistant).left),
      );
      await tester.tap(assistant);
      await pumpRecoveryUntil(
        tester,
        () => find.text('开启校园助手？').evaluate().isNotEmpty,
      );
      expect(client.codeRequests, 0);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(code);
      await pumpRecoveryUntil(tester, () => client.codeRequests == 1);
      expect(find.text('付款码'), findsOneWidget);
    });
  });

  testWidgets('首页只在点按付款码后取码，取码失败仍可查流水，余额偏好按账号保存', (tester) async {
    final prefs = _Preferences();
    final client = _CardClient();
    final hidden = _settings.copyWith(biometric: false, hideBalance: true);
    final store = CampusCardSettingsStore(scope: 'synthetic', values: prefs);
    await store.write('fixture-user', hidden);
    final shell = await _mount(
      tester,
      client,
      preferences: prefs,
      destination: UiDestination.home,
    );
    expect(client.codeRequests, 0);
    expect(
      (await shell.host.readCampusCardSettings())?.encode(),
      hidden.encode(),
    );
    expect(await store.read('another-account'), isNull);
    await tester.tap(find.byTooltip('校园卡付款码'));
    await tester.pumpAndSettle();
    expect(find.byType(CampusCardView), findsOneWidget);
    expect(client.codeRequests, 1);
    await tester.tap(find.text('流水'));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂无交易流水'), findsOneWidget);
    expect(client.codeRequests, 1);
    expect(client.payments, 0);
  });

  testWidgets('充值前验证取消、锁定、未录入、通道错误时不写标记，只有明确成功才付款一次', (tester) async {
    final prefs = _Preferences();
    await CampusCardSettingsStore(
      scope: 'synthetic',
      values: prefs,
    ).write('fixture-user', protected);
    final client = _CardClient();
    final log = LocalDiagnostics();
    final responses = [
      'cancelled',
      'locked',
      'notEnrolled',
      'error',
      'verified',
    ];
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'verifyPayCode') return 'cancelled';
      calls.add(call);
      final response = responses.removeAt(0);
      if (response == 'error') throw PlatformException(code: 'private-fixture');
      return response;
    });
    final shell = await _mount(
      tester,
      client,
      preferences: prefs,
      diagnostics: log,
    );
    await _openRecharge(tester);
    for (final prompt in ['已取消验证', '生物验证已锁定', '请先在系统设置', '生物验证暂不可用', '已支付']) {
      await tester.tap(find.byKey(const ValueKey('campus-card-pay')));
      await tester.pumpAndSettle();
      expect(find.textContaining('确认后需通过生物验证'), findsNothing);
      expect(find.textContaining('若有同类未支付订单'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
      await tester.pumpAndSettle();
      expect(find.textContaining(prompt), findsOneWidget);
      expect(client.payments, responses.isEmpty ? 1 : 0);
      expect(prefs.markers, responses.isEmpty ? ['true'] : isEmpty);
      expect(await shell.host.readCampusCardReview(), isFalse);
    }
    expect(calls.map((c) => c.method), everyElement('verifyPayment'));
    expect(calls.map((c) => c.arguments), everyElement(isNull));
    expect(log.exportText(), isNot(contains('private-fixture')));
  });

  final cardPage = find.byType(CampusCardView, skipOffstage: false);
  final guide = find.text('开启校园卡生物验证？');
  final payEntry = find.byTooltip('校园卡付款码');

  for (final enable in [false, true]) {
    testWidgets('首次从首页进入校园卡前引导${enable ? '开启' : '跳过'}，保存后才跳转，跨入口记住选择', (
      tester,
    ) async {
      final prefs = _Preferences();
      final client = _CardClient();
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'isAvailable') return true;
        return 'verified';
      });
      final store = CampusCardSettingsStore(scope: 'synthetic', values: prefs);
      if (enable) await store.write('fixture-user', _settings);
      final shell = await _mount(
        tester,
        client,
        preferences: prefs,
        destination: UiDestination.home,
      );
      expect(calls, isEmpty);
      await tester.tap(payEntry);
      await tester.pumpAndSettle();
      expect(guide, findsOneWidget);
      expect(cardPage, findsNothing);
      expect(client.codeRequests, 0);
      expect(calls, ['isAvailable']);

      prefs.settingsWriteGate = Completer<void>();
      await tester.tap(find.text(enable ? '开启' : '暂不开启'));
      await tester.pumpAndSettle();
      expect(cardPage, findsNothing);
      expect(client.codeRequests, 0);
      expect(calls, ['isAvailable', if (enable) 'verifySettings']);
      prefs.settingsWriteGate!.complete();
      await tester.pumpAndSettle();
      expect(cardPage, findsOneWidget);
      expect(client.codeRequests, 1);
      final stored = (await shell.host.readCampusCardSettings())!;
      expect(stored.hasBiometricChoice, isTrue);
      expect(stored.biometric, enable);
      expect(stored.wallet, enable ? _settings.wallet : null);
      expect(await store.read('other-account'), isNull);
      await tester.tap(find.text('充值'));
      await tester.pumpAndSettle();
      expect(guide, findsNothing);
      final next = _CardClient();
      await _mount(tester, next, preferences: prefs);
      await _openRecharge(tester);
      expect(guide, findsNothing);
      expect(calls, [
        'isAvailable',
        if (enable) ...['verifySettings', 'verifyPayCode', 'verifyPayCode'],
      ]);
      expect(client.payments + next.payments, 0);
      expect(prefs.markers, isEmpty);
    });
  }

  testWidgets('校园服务首次进入也先引导，返回或取消系统验证不跳转、不默认关闭保护', (tester) async {
    final client = _CardClient();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      return call.method == 'isAvailable' ? true : 'cancelled';
    });
    final shell = await _mount(tester, client);
    for (final cancel in [false, true]) {
      await tester.tap(find.text('校园卡'));
      await tester.pumpAndSettle();
      expect(guide, findsOneWidget);
      expect(cardPage, findsNothing);
      if (cancel) {
        await tester.tap(find.text('开启'));
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(cardPage, findsNothing);
      expect(client.codeRequests, 0);
      expect(await shell.host.readCampusCardSettings(), isNull);
    }
  });

  testWidgets('首次支付等待当前账号设置，写入失败时保留首页和引导机会', (tester) async {
    final prefs = _Preferences()..readGate = Completer<void>();
    final client = _CardClient();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'isAvailable');
      return true;
    });
    await _mount(
      tester,
      client,
      preferences: prefs,
      destination: UiDestination.home,
    );
    await tester.tap(payEntry);
    await tester.pumpAndSettle();
    expect(guide, findsNothing);
    expect(cardPage, findsNothing);
    prefs.readGate!.complete();
    await tester.pumpAndSettle();
    expect(guide, findsOneWidget);
    prefs
      ..failOnRead = false
      ..fail = '.campus-card.';
    await tester.tap(find.text('暂不开启'));
    await tester.pumpAndSettle();
    expect(cardPage, findsNothing);
    expect(client.codeRequests, 0);
    prefs.fail = null;
    await tester.tap(payEntry);
    await tester.pumpAndSettle();
    expect(guide, findsOneWidget);
    await tester.tap(find.text('暂不开启'));
    await tester.pumpAndSettle();
    expect(cardPage, findsOneWidget);
    expect(client.codeRequests, 1);
  });

  testWidgets('等待首次引导期间离开首页，迟到结果不会弹窗或打开校园卡', (tester) async {
    final available = Completer<bool>();
    final client = _CardClient();
    var checks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'isAvailable');
      checks++;
      return available.future;
    });
    await _mount(tester, client, destination: UiDestination.home);
    await tester.tap(payEntry);
    await tester.tap(payEntry);
    await tester.pump();
    expect(checks, 1);
    await tester.tap(find.byKey(const ValueKey('tab-校园')));
    await tester.pumpAndSettle();
    available.complete(true);
    await tester.pumpAndSettle();
    expect(guide, findsNothing);
    expect(cardPage, findsNothing);
    expect(client.codeRequests, 0);
  });

  testWidgets('付款码默认受保护，关闭需要验证，重启沿用选择，重新开启总开关时恢复保护', (tester) async {
    final prefs = _Preferences();
    final store = CampusCardSettingsStore(scope: 'synthetic', values: prefs);
    await store.write(
      'fixture-user',
      protected.copyWith(skipQuickBiometric: true),
    );
    final client = _CardClient();
    final actions = <String>[];
    final answers = ['cancelled', 'locked', 'verified', 'verified', 'verified'];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      actions.add(call.method);
      expect(call.arguments, isNull);
      return answers.removeAt(0);
    });
    await _mount(
      tester,
      client,
      preferences: prefs,
      destination: UiDestination.home,
    );
    await tester.tap(find.byTooltip('校园卡付款码'));
    await tester.pumpAndSettle();
    expect(find.text('付款码已锁定'), findsOneWidget);
    expect(client.codeRequests, 0);
    await tester.tap(find.text('充值'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('支付设置'));
    await tester.pumpAndSettle();
    for (final enabled in [true, false]) {
      await tester.tap(find.text('出示付款码前验证'));
      await tester.pumpAndSettle();
      expect((await store.read('fixture-user'))!.verifyPayCode, enabled);
    }
    final next = _CardClient();
    await _mount(tester, next, preferences: prefs);
    await _openRecharge(tester);
    expect(next.codeRequests, 1);
    await tester.tap(find.byTooltip('支付设置'));
    await tester.pumpAndSettle();
    for (final enabled in [false, true]) {
      await tester.tap(find.text('使用生物验证'));
      await tester.pumpAndSettle();
      expect((await store.read('fixture-user'))!.verifyPayCode, enabled);
    }
    expect(actions, ['verifyPayCode', ...List.filled(4, 'verifySettings')]);
  });

  testWidgets('设备未就绪时不显示引导，之后可以从支付设置独立开启或关闭', (tester) async {
    final prefs = _Preferences();
    final client = _CardClient();
    final shell = await _mount(tester, client, preferences: prefs);
    final results = ['verified', 'cancelled', 'verified'];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'isAvailable') return false;
      expect(call.method, 'verifySettings');
      return results.removeAt(0);
    });
    await _openRecharge(tester);
    await tester.tap(find.byTooltip('支付设置'));
    await tester.pumpAndSettle();
    expect(find.text('保存'), findsNothing);
    for (final opening in [true, false]) {
      await tester.tap(find.text('使用生物验证'));
      await tester.pumpAndSettle();
      final stored = (await shell.host.readCampusCardSettings())!;
      expect(stored.biometric, isTrue);
      expect(stored.thresholdCents, 0);
      if (!opening) expect(find.textContaining('设置未更改'), findsOneWidget);
    }
    await tester.tap(find.text('使用生物验证'));
    await tester.pumpAndSettle();
    expect((await shell.host.readCampusCardSettings())?.biometric, isFalse);
    expect(results, isEmpty);
    expect(client.payments, 0);
  });

  testWidgets('读取验证策略失败时禁止手动付款，恢复读取后仍需生物验证', (tester) async {
    final prefs = _Preferences();
    await CampusCardSettingsStore(
      scope: 'synthetic',
      values: prefs,
    ).write('fixture-user', protected);
    prefs.fail = '.campus-card.';
    final client = _CardClient();
    await _mount(tester, client, preferences: prefs);
    await tester.tap(find.text('校园卡'));
    await tester.pumpAndSettle();
    expect(find.text('无法读取支付设置'), findsOneWidget);
    expect(client.codeRequests, 0);
    await tester.tap(find.text('充值'));
    await tester.pumpAndSettle();
    final pay = find.byKey(const ValueKey('campus-card-pay'));
    expect(tester.widget<FilledButton>(pay).onPressed, isNull);
    prefs.fail = null;
    await tester.tap(find.text('重新读取设置'));
    await tester.pumpAndSettle();
    await tester.tap(pay);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
    await tester.pumpAndSettle();
    expect(find.textContaining('生物验证暂不可用'), findsOneWidget);
    expect(client.payments, 0);
    expect(prefs.markers, isEmpty);
  });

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
    await _openRecharge(tester);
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
      await _openRecharge(tester);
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
    await tester.tap(find.text('校园卡'));
    // 验证偏好仍在恢复，付款码不能在此时请求，充值页签仍可打开。
    final recharge = find.text('充值').hitTestable();
    await tester.runAsync(
      () => pumpRecoveryUntil(
        tester,
        () => recharge.evaluate().isNotEmpty,
        settle: false,
      ),
    );
    expect(client.codeRequests, 0);
    await tester.tap(recharge);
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
