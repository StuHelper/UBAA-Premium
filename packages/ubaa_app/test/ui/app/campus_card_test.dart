import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/domain.dart';
import 'package:ubaa_app/ui.dart';

import '../support/home_shell_harness.dart' show ShellFixture;

const _quick = CampusCardSettings(
  wallet: 'icbc',
  thresholdCents: 1000,
  rechargeCents: 5000,
);

class _Portal implements CampusAccountService {
  String? balance = '9.99';
  DateTime? fetchedAt;
  CampusArea? onlineCardCampus = CampusArea.beijing;
  int reads = 0;
  Completer<void>? gate;

  @override
  Future<CampusMetrics> metrics() async {
    reads++;
    await gate?.future;
    final at = fetchedAt ?? clock.now();
    return CampusMetrics(
      onlineCardCampus: onlineCardCampus,
      cardBalance: switch (balance) {
        final String amount => CampusMetricValue(
          CampusAmount(value: amount, unit: '元'),
          fetchedAt: at,
        ),
        null => CampusMetricFailure('合成查询错误', fetchedAt: at),
      },
      networkBalance: null,
      unreadMail: null,
      borrowedBooks: null,
      cloudStorageRemaining: null,
    );
  }

  @override
  Future<CampusAccountSnapshot> cached() async => const CampusAccountSnapshot();

  @override
  Future<PortalProfile> identity() async => throw UnimplementedError();

  @override
  Future<NetworkUsage> networkUsage() async => throw UnimplementedError();
}

class _Payments implements CampusCardService {
  int balanceReads = 0;
  int walletReads = 0;
  int currentBalance = 4200;
  bool unknown = false;
  CampusCardPayment result = CampusCardPayment.paid;
  bool offline = false;
  List<String> boundWallets = ['icbc', 'ccb'];
  Completer<void>? gate;
  final submitted = <(int, String)>[];

  @override
  Future<int> balance() async {
    balanceReads++;
    if (offline) throw StateError('合成余额查询错误');
    return currentBalance;
  }

  @override
  Future<List<String>> wallets() async {
    walletReads++;
    if (offline) throw StateError('合成钱包查询错误');
    return boundWallets;
  }

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) async {
    submitted.add((cents, wallet));
    await gate?.future;
    if (unknown) {
      throw const UiError(
        code: UbaaErrorCode.outcomeUnknown,
        title: '请核对',
        message: '充值结果待核对',
      );
    }
    currentBalance += cents;
    return result;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Portal? portal,
  _Payments payments, {
  CampusCardSettings? settings = _quick,
  Future<void> Function(CampusCardSettings)? save,
  Size size = const Size(430, 1050),
  double textScale = 1,
  bool dark = false,
  AccountScope scope = const AccountScope(
    campusPreference: CampusPreference.auto,
    detectedCampus: CampusArea.beijing,
  ),
  String accountId = 'account-a',
  bool connecting = false,
  int preferencesRevision = 0,
  Future<bool> Function()? readReview,
  Future<void> Function(bool)? saveReview,
  ValueNotifier<CampusAccountOverview>? overview,
  bool writeEnabled = true,
  HomeState? homeState,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: (dark ? UbaaTheme.dark() : UbaaTheme.light()).copyWith(
        platform: TargetPlatform.windows,
      ),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: child!,
      ),
      home: AccountScopeScope(
        controls: AccountScopeControls(scope: scope),
        child: ShellFixture(
          cacheAccountId: accountId,
          connecting: connecting,
          localPreferencesRevision: preferencesRevision,
          onReadCampusCardReview: readReview,
          onSaveCampusCardReview: saveReview,
          campusOverview: overview,
          writeEnabled: writeEnabled,
          homeState: homeState,
          user: const UserSummary(username: 'fixture', displayName: '测试同学'),
          campusAccountService: portal,
          campusCardService: payments,
          onReadCampusCardSettings: () async => settings,
          onSaveCampusCardSettings: save,
        ).build(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('首页待办用门户余额和设置直接提交一笔，完成后收起旧提示', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    await _open(tester, portal, payments);

    final quickPay = find.widgetWithText(FilledButton, '充值 ¥50');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-todos')),
        matching: quickPay,
      ),
      findsOneWidget,
    );
    expect(find.text('校园卡余额'), findsOneWidget);
    expect(find.text('¥9.99'), findsOneWidget);
    expect(find.text('中国工商银行钱包'), findsOneWidget);
    expect(portal.reads, 1);
    expect(payments.balanceReads, 0);
    expect(payments.walletReads, 0);
    expect(payments.submitted, isEmpty);

    await tester.ensureVisible(quickPay);
    await tester.pumpAndSettle();
    await tester.tap(quickPay);
    await tester.pumpAndSettle();
    expect(payments.submitted, [(5000, 'icbc')]);
    expect(quickPay, findsNothing);
    expect(payments.balanceReads, 0);
  });

  testWidgets('同号断网重连、重载偏好仍等待同一笔付款，回执到达后才解除保护', (tester) async {
    final portal = _Portal();
    final payments = _Payments()..gate = Completer();
    final writes = <bool>[];
    Future<void> show({bool offline = false, int revision = 0}) => _open(
      tester,
      portal,
      payments,
      connecting: offline,
      preferencesRevision: revision,
      readReview: () async => writes.lastOrNull ?? false,
      saveReview: (pending) async => writes.add(pending),
    );
    await show();
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    final callback = tester.widget<FilledButton>(pay).onPressed!;
    await tester.tap(pay);
    await tester.pump();
    expect(writes, [true]);
    expect(payments.submitted, [(5000, 'icbc')]);
    await show(offline: true);
    await show();
    await show(revision: 1);
    expect(find.text('正在充值…'), findsOneWidget);
    expect(find.text('查看'), findsNothing);
    expect(pay, findsNothing);
    callback();
    payments.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('已支付 ¥50.00。'), findsOneWidget);
    expect(payments.submitted, [(5000, 'icbc')]);
    expect(writes, [true, false]);
  });

  testWidgets('我的页面更新余额或读取失败，同一首页的旧按钮立即失效', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    await _open(tester, portal, payments);
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    final old = tester.widget<FilledButton>(pay).onPressed!;
    for (final balance in ['51', '1.23', null]) {
      portal.balance = balance;
      await tester.tap(find.byKey(const ValueKey('tab-我的')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tab-首页')));
      await tester.pumpAndSettle();
      expect(pay, balance == '1.23' ? findsOneWidget : findsNothing);
      old();
      await tester.pump();
      expect(payments.submitted, isEmpty);
    }
  });

  testWidgets('首页付款完成后重读同一旧余额不能恢复按钮，有效期届满也不可再点击', (tester) async {
    final portal = _Portal()..fetchedAt = clock.now();
    final payments = _Payments();
    await _open(tester, portal, payments);
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    await tester.tap(pay);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭充值提示'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
    portal.fetchedAt = clock.now();
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    final old = tester.widget<FilledButton>(pay).onPressed!;
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
    old();
    expect(payments.submitted, [(5000, 'icbc')]);
  });

  testWidgets('写入本地标记期间收到新的高余额时取消快捷付款，迟到的低余额不复用', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    final overview = ValueNotifier(const CampusAccountOverview());
    final saved = Completer<void>();
    final writes = <bool>[];
    await _open(
      tester,
      portal,
      payments,
      overview: overview,
      saveReview: (pending) async {
        writes.add(pending);
        if (pending) await saved.future;
      },
    );
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    final older = await portal.metrics();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(pay);
    await tester.pump();
    expect(writes, [true]);
    expect(payments.submitted, isEmpty);
    portal.balance = '20';
    overview.value = CampusAccountOverview(
      metrics: CampusSection.ready(await portal.metrics()),
    );
    saved.complete();
    await tester.pumpAndSettle();
    expect(writes, [true, false]);
    expect(payments.submitted, isEmpty);
    await tester.tap(find.byTooltip('关闭充值提示'));
    await tester.pumpAndSettle();
    overview.value = CampusAccountOverview(metrics: CampusSection.ready(older));
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
  });

  for (final unavailable in [false, true]) {
    testWidgets('钱包${unavailable ? "读取失败" : "全部解绑"}时单独关闭快捷提醒并保留原配置', (
      tester,
    ) async {
      final payments = _Payments()
        ..offline = unavailable
        ..boundWallets = [];
      CampusCardSettings? stored;
      await _open(
        tester,
        _Portal(),
        payments,
        save: (value) async => stored = value,
      );
      await tester.tap(find.text('¥9.99'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('快捷充值设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭提醒'));
      await tester.pumpAndSettle();
      expect(stored?.encode(), {..._quick.encode(), 'threshold': 0});
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, '充值 ¥50'), findsNothing);
      expect(payments.submitted, isEmpty);
    });
  }

  testWidgets('详情页读取较高余额后，首页快捷充值和旧按钮回调均失效', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    await _open(tester, portal, payments);
    final quickPay = find.widgetWithText(FilledButton, '充值 ¥50');
    final old = tester.widget<FilledButton>(quickPay).onPressed!;
    await tester.tap(find.text('¥9.99'));
    await tester.pumpAndSettle();
    expect(find.text('¥42.00'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(quickPay, findsNothing);
    old();
    await tester.pumpAndSettle();
    expect(payments.submitted, isEmpty);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(quickPay, findsOneWidget);
  });

  testWidgets('刷新时收起旧提示；余额等于阈值或门户查询失败不出现按钮', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    await _open(tester, portal, payments);
    final refresh = find.byTooltip('刷新');
    final quickPay = find.widgetWithText(FilledButton, '充值 ¥50');
    expect(quickPay, findsOneWidget);

    portal.balance = '10.00';
    portal.gate = Completer();
    await tester.tap(refresh);
    await tester.pump();
    expect(quickPay, findsNothing);
    portal.gate!.complete();
    await tester.pumpAndSettle();
    expect(quickPay, findsNothing);

    portal.balance = null;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(portal.reads, 3);
    expect(quickPay, findsNothing);
    expect(payments.balanceReads, 0);
    expect(payments.submitted, isEmpty);
  });

  testWidgets('北京账户刷新时返回缓存或改判杭州，低余额不能触发快捷充值', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    final quickPay = find.widgetWithText(FilledButton, '充值 ¥50');
    await _open(tester, portal, payments);
    expect(quickPay, findsOneWidget);
    for (final source in [null, CampusArea.hangzhou]) {
      portal.onlineCardCampus = source;
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(quickPay, findsNothing);
    }
    expect(portal.reads, 3);
    expect(payments.submitted, isEmpty);
  });

  testWidgets('杭州校区不按易通余额推荐充值，切换校区丢弃上次在途读数', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    const hangzhou = AccountScope(
      campusPreference: CampusPreference.auto,
      detectedCampus: CampusArea.hangzhou,
    );
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    await _open(tester, portal, payments, scope: initialAccountScope);
    expect(portal.reads, 0);
    expect(pay, findsNothing);
    await _open(tester, portal, payments, scope: hangzhou);
    expect(portal.reads, 0);
    expect(pay, findsNothing);

    portal.gate = Completer();
    await _open(tester, portal, payments);
    expect(portal.reads, 1);
    await _open(tester, portal, payments, scope: hangzhou);
    portal.gate!.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(portal.reads, 1);
    expect(pay, findsNothing);
    expect(payments.submitted, isEmpty);
  });

  testWidgets('门户服务撤销、离线或关闭写入时不可沿用上次的快捷付款', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    await _open(tester, portal, payments);
    expect(pay, findsOneWidget);
    await _open(tester, null, payments);
    expect(pay, findsNothing);
    await _open(tester, portal, payments, connecting: true);
    expect(pay, findsNothing);
    await _open(tester, portal, payments, writeEnabled: false);
    expect(pay, findsNothing);
    await tester.tap(find.byKey(const ValueKey('tab-校园')));
    await tester.pumpAndSettle();
    expect(find.text('校园卡充值'), findsNothing);
    expect(portal.reads, 1);
    expect(payments.submitted, isEmpty);
  });

  testWidgets('低余额提示不掩盖其他待办加载失败和重试入口', (tester) async {
    final home = HomeState(
      now: DateTime.utc(2026, 11, 13),
      schedule: const HomeScheduleState(
        date: '2026-11-13',
        slot: SlotState<ReadResult<BridgeTodaySchedule>>(),
      ),
      projected: true,
      projectionFailure: StateError('合成待办错误'),
    );
    await _open(tester, _Portal(), _Payments(), homeState: home);
    expect(find.widgetWithText(FilledButton, '充值 ¥50'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-todos-failed')), findsOneWidget);
    expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
  });

  testWidgets('确认弹窗打开后切换账号会关闭旧弹窗，不能向新账号提交', (tester) async {
    final first = _Payments();
    final next = _Payments();
    await _open(tester, _Portal(), first);
    await tester.tap(find.text('¥9.99'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campus-card-pay')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '确认充值'), findsOneWidget);
    await _open(
      tester,
      _Portal(),
      next,
      accountId: 'account-b',
      settings: null,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(FilledButton, '充值 ¥50'), findsNothing);
    expect(first.submitted, isEmpty);
    expect(next.submitted, isEmpty);
  });

  testWidgets('切号前发起的付款迟到时不会影响新账号的余额和付款状态', (tester) async {
    final first = _Payments()..gate = Completer();
    final next = _Payments();
    await _open(tester, _Portal(), first);
    await tester.tap(find.widgetWithText(FilledButton, '充值 ¥50'));
    await tester.pump();
    expect(first.submitted, [(5000, 'icbc')]);
    await _open(
      tester,
      _Portal(),
      next,
      accountId: 'account-b',
      settings: const CampusCardSettings(
        wallet: 'ccb',
        thresholdCents: 1500,
        rechargeCents: 2000,
      ),
    );
    first.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '充值 ¥20'), findsOneWidget);
    expect(find.text('中国建设银行钱包'), findsOneWidget);
    expect(next.submitted, isEmpty);
  });

  testWidgets('已支付待同步时刷新余额、返回首页均不会放行第二笔，明确核对后恢复', (tester) async {
    final payments = _Payments()..result = CampusCardPayment.syncing;
    await _open(tester, _Portal(), payments);
    await tester.tap(find.text('¥9.99'));
    await tester.pumpAndSettle();
    final pay = find.byKey(const ValueKey('campus-card-pay'));
    await tester.tap(pay);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新航财通余额'));
    await tester.pumpAndSettle();
    expect(find.textContaining('等待校园卡同步'), findsOneWidget);
    expect(pay, findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '充值 ¥50'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, '查看'));
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, '已核对交费记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '已核对'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(pay).onPressed, isNotNull);
    expect(payments.submitted, [(5000, 'icbc')]);
  });

  testWidgets('付款未确认时只显示核对入口，刷新也不能再次付款', (tester) async {
    final payments = _Payments()..unknown = true;
    await _open(tester, _Portal(), payments);
    final pay = find.widgetWithText(FilledButton, '充值 ¥50');
    await tester.ensureVisible(pay);
    await tester.pumpAndSettle();
    await tester.tap(pay);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(pay, findsNothing);
    expect(find.textContaining('航财通交费记录'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '查看'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '查看'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('campus-card-pay')), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, '已核对交费记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('campus-card-pay')), findsNothing);
    expect(payments.submitted, [(5000, 'icbc')]);
  });

  testWidgets('充值页读取航财通余额和钱包，自定义金额确认后才支付', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    await _open(tester, portal, payments, save: (_) async {});
    final lowBalance = find.text('¥9.99');
    await tester.ensureVisible(lowBalance);
    await tester.pumpAndSettle();
    await tester.tap(lowBalance);
    await tester.pumpAndSettle();
    expect(find.text('¥42.00'), findsOneWidget);
    expect(payments.walletReads, 1);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中国建设银行钱包').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0.10');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '充值 ¥0.10'));
    await tester.pumpAndSettle();
    expect(payments.submitted, isEmpty);
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('¥0.10')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('中国建设银行钱包')),
      findsOneWidget,
    );
    expect(find.textContaining('未支付订单'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '确认充值'));
    await tester.pumpAndSettle();
    expect(payments.submitted, [(10, 'ccb')]);
    expect(find.text('¥42.10'), findsOneWidget);
    expect(portal.reads, 1);
  });

  testWidgets('快捷设置从账户钱包中选择，并以设置的分值在首页提交', (tester) async {
    final portal = _Portal();
    final payments = _Payments();
    CampusCardSettings? stored;
    await _open(
      tester,
      portal,
      payments,
      settings: null,
      save: (value) async => stored = value,
      size: const Size(360, 800),
      textScale: 1.4,
    );
    expect(portal.reads, 0);

    await tester.tap(find.byKey(const ValueKey('tab-校园')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('校园卡充值'));
    await tester.pumpAndSettle();
    expect(payments.walletReads, 1);
    await tester.tap(find.byTooltip('快捷充值设置'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    await tester.tap(
      find.descendant(
        of: dialog,
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('中国建设银行钱包').last);
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), '15.01');
    await tester.enterText(fields.at(1), '0.10');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(stored?.encode(), {
      'wallet': 'ccb',
      'threshold': 1501,
      'recharge': 10,
    });
    expect(payments.submitted, isEmpty);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tab-首页')));
    await tester.pumpAndSettle();
    final quickPay = find.widgetWithText(FilledButton, '充值 ¥0.10');
    await tester.ensureVisible(quickPay);
    await tester.pumpAndSettle();
    await tester.tap(quickPay);
    await tester.pumpAndSettle();
    expect(payments.submitted, [(10, 'ccb')]);
  });

  testWidgets('深色窄屏和大字下完整展示钱包与金额，付款中不能重复提交', (tester) async {
    final payments = _Payments()..gate = Completer<void>();
    await _open(
      tester,
      _Portal(),
      payments,
      size: const Size(320, 760),
      dark: true,
      textScale: 1.6,
      settings: const CampusCardSettings(
        wallet: 'psbc',
        thresholdCents: 1200,
        rechargeCents: 10000,
      ),
    );
    final pay = find.widgetWithText(FilledButton, '充值 ¥100');
    await tester.ensureVisible(pay);
    await tester.pumpAndSettle();
    expect(find.text('中国邮政储蓄银行钱包'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(pay);
    await tester.tap(pay);
    await tester.pump();
    expect(find.text('正在充值…'), findsOneWidget);
    expect(pay, findsNothing);
    expect(payments.submitted, [(10000, 'psbc')]);
    payments.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('已支付 ¥100.00。'), findsOneWidget);
    expect(find.byTooltip('关闭充值提示'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏大字下余额标题仍在一行，只有一个钱包时直接显示名称', (tester) async {
    final payments = _Payments()..boundWallets = ['psbc'];
    await _open(
      tester,
      _Portal(),
      payments,
      size: const Size(340, 810),
      textScale: 1.45,
      save: (_) async {},
    );
    await tester.ensureVisible(find.text('¥9.99'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('¥9.99'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.text('航财通余额')).height,
      lessThanOrEqualTo(tester.getSize(find.byTooltip('刷新航财通余额')).height),
    );
    expect(find.text('中国邮政储蓄银行钱包'), findsOneWidget);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(tester.takeException(), isNull);
    expect(payments.submitted, isEmpty);
  });

  testWidgets('宽屏双列待办仍可从余额进入充值页，点击金额不扣款', (tester) async {
    final payments = _Payments();
    await _open(tester, _Portal(), payments, size: const Size(1170, 890));
    final amount = find.text('¥9.99');
    await tester.ensureVisible(amount);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(amount);
    await tester.pumpAndSettle();
    expect(find.text('¥42.00'), findsOneWidget);
    expect(payments.submitted, isEmpty);
  });

  testWidgets('预设和手输金额保持一致，取消确认不会提交，错误金额禁用充值', (tester) async {
    final payments = _Payments();
    await _open(tester, _Portal(), payments, dark: true);
    await tester.ensureVisible(find.text('¥9.99'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('¥9.99'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('¥20'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '20.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '充值 ¥20.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '12.345');
    await tester.pump();
    expect(find.textContaining('两位小数'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('campus-card-pay')))
          .onPressed,
      isNull,
    );
    expect(payments.submitted, isEmpty);
  });

  testWidgets('航财通不可用时不伪造零余额，刷新钱包后才可付款', (tester) async {
    final payments = _Payments()..offline = true;
    await _open(tester, _Portal(), payments);
    await tester.ensureVisible(find.text('¥9.99'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('¥9.99'));
    await tester.pumpAndSettle();
    expect(find.text('¥0.00'), findsNothing);
    expect(find.textContaining('暂时无法读取'), findsNWidgets(2));
    final pay = find.byKey(const ValueKey('campus-card-pay'));
    expect(tester.widget<FilledButton>(pay).onPressed, isNull);
    payments.offline = false;
    payments.boundWallets = [];
    await tester.tap(find.byTooltip('刷新航财通余额'));
    await tester.tap(find.byTooltip('刷新已绑定钱包'));
    await tester.pumpAndSettle();
    expect(find.text('¥42.00'), findsOneWidget);
    expect(find.textContaining('未找到可用'), findsOneWidget);
    expect(tester.widget<FilledButton>(pay).onPressed, isNull);
    payments.boundWallets = ['icbc'];
    await tester.tap(find.byTooltip('刷新已绑定钱包'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(pay).onPressed, isNotNull);
    expect(payments.submitted, isEmpty);
  });
}
