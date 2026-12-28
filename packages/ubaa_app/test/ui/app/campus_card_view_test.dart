import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/domain.dart';
import 'package:ubaa_app/src/ui/features/campus_card/home.dart';
import 'package:ubaa_app/src/ui/features/campus_card/view.dart';
import 'package:ubaa_app/ui.dart' show UbaaTheme;
import 'package:ubaa_test_support/recovery.dart' show pumpRecoveryUntil;

// 单色像素，仅用于验证 PNG 展示和释放。
CampusCardPayCode _code([String name = '合成同学']) => CampusCardPayCode(
  name: name,
  studentId: 'fixture-id',
  balanceCents: 2307,
  imagePng: base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  ),
  fetchedAt: DateTime.utc(2026, 12, 29, 4, 8, 16).millisecondsSinceEpoch,
);

const _meal = CampusCardTrade(
  date: '2026-12-29 12:07:30',
  merchant: '合成食堂',
  kind: '消费',
  amountCents: 1250,
  balanceCents: 2307,
);
const _other = CampusCardTrade(
  date: '2026-12-28 08:10:00',
  merchant: '',
  kind: '补款',
  amountCents: -5,
  balanceCents: 3557,
);

class _Service implements CampusCardService {
  int codes = 0;
  int walletsRead = 0;
  int balancesRead = 0;
  final requests = <(int, int)>[];
  Future<CampusCardPayCode> Function() readCode = () async => _code();
  Future<CampusCardTrades> Function(int, int) readPage = (days, page) async =>
      const CampusCardTrades(items: [], hasMore: false);

  @override
  Future<CampusCardPayCode> payCode() {
    codes++;
    return readCode();
  }

  @override
  Future<CampusCardTrades> trades({required int days, required int page}) {
    requests.add((days, page));
    return readPage(days, page);
  }

  @override
  Future<int> balance() async {
    balancesRead++;
    return 999;
  }

  @override
  Future<List<String>> wallets() async {
    walletsRead++;
    return ['icbc'];
  }

  @override
  Future<CampusCardPayment> recharge(int cents, String wallet) =>
      throw UnimplementedError();
}

class _Page {
  final service = _Service();
  CampusCardVerifier? verify = (_) async => true;
  final _changes = ValueNotifier(0);
  bool active = true;
  CampusCardSettings? settings;
  late final card = CampusCardHome(
    changed: () => _changes.value++,
    readSettings: () async => settings,
    canOfferBiometrics: () async => true,
    saveSettings: (value) async => settings = value,
    readReview: () async => false,
    saveReview: (_) async {},
    now: clock.now,
    metricsSlot: () => null,
  );

  void bind(_Service service) {
    card.bind(
      verify: verify,
      service: service,
      portal: null,
      overview: null,
      reset: true,
      accountChanged: true,
    );
    _changes.value++;
  }

  void setActive(bool value) {
    active = value;
    _changes.value++;
  }

  Future<void> open(
    WidgetTester tester, {
    CampusCardTab tab = CampusCardTab.payment,
    bool narrow = false,
  }) async {
    if (narrow) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 760);
      addTearDown(tester.view.reset);
    }
    bind(service);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      card.dispose();
      _changes.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: narrow ? UbaaTheme.dark() : UbaaTheme.light(),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: _changes,
            builder: (context, _, _) => MediaQuery.withClampedTextScaling(
              minScaleFactor: narrow ? 1.5 : 1,
              child: CampusCardView(
                card: card,
                active: active,
                initialTab: tab,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }
}

final _image = find.byType(RawImage, skipOffstage: false);

Future<void> _waitForImage(WidgetTester tester) async {
  await tester.runAsync(
    () => pumpRecoveryUntil(tester, () => _image.evaluate().isNotEmpty),
  );
  expect(_image, findsOneWidget);
}

void main() {
  testWidgets('重开页面时等待上一笔取码结束，不向已离开的页面发码', (tester) async {
    final page = _Page();
    addTearDown(page.card.dispose);
    page.bind(page.service);
    await page.card.loadSettings();
    final gate = Completer<CampusCardPayCode>();
    page.service.readCode = () => gate.future;
    final first = page.card.requestCode(() => true);
    var visible = true;
    final next = page.card.requestCode(() => visible);
    expect(page.service.codes, 1);
    visible = false;
    gate.complete(_code());
    await first;
    expect(await next, isNull);
    expect(page.service.codes, 1);
  });

  testWidgets('验证通过才取码，同次展示无需重复验证，切回付款码或恢复前台须重新验证', (tester) async {
    final approvals = <Completer<bool>>[];
    final page = _Page()
      ..settings = CampusCardSettings.defaults.copyWith(biometric: true)
      ..verify = (purpose) {
        expect(purpose, CampusCardVerification.payCode);
        approvals.add(Completer<bool>());
        return approvals.last.future;
      };
    await page.open(tester);
    expect(approvals, hasLength(1));
    expect(page.service.codes, 0);
    // 系统生物验证弹窗可能在 Activity 重新获得焦点前返回成功。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    approvals.single.complete(true);
    await tester.pump();
    expect(page.service.codes, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _waitForImage(tester);
    await tester.pump(const Duration(seconds: 15));
    await _waitForImage(tester);
    await tester.ensureVisible(find.text('刷新付款码'));
    await tester.tap(find.text('刷新付款码'));
    await tester.pump();
    await _waitForImage(tester);
    expect(page.service.codes, 3);
    expect(approvals, hasLength(1));
    await tester.tap(find.text('流水'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('付款码'));
    await tester.pump();
    expect(approvals, hasLength(2));
    approvals.last.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('付款码已锁定'), findsOneWidget);
    expect(_image, findsNothing);
    expect(page.service.codes, 3);
    await tester.tap(find.text('重新验证'));
    approvals.last.complete(true);
    await tester.pump();
    await _waitForImage(tester);
    expect(page.service.codes, 4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(approvals, hasLength(4));
    expect(_image, findsNothing);
    expect(page.service.codes, 4);
    page.setActive(false);
    await tester.pump();
    approvals.last.complete(true);
    await tester.pump();
    expect(page.service.codes, 4);
  });

  testWidgets('保护已开启时缺少系统验证能力不得降级取码', (tester) async {
    final page = _Page()
      ..settings = CampusCardSettings.defaults.copyWith(biometric: true)
      ..verify = null;
    await page.open(tester);
    await tester.pumpAndSettle();
    expect(find.text('付款码已锁定'), findsOneWidget);
    expect(page.service.codes, 0);
  });

  testWidgets('付款码只在前台显示，余额开关保留支付设置，切到充值时按需查询且不重复引导', (tester) async {
    final page = _Page()
      ..settings = const CampusCardSettings(
        wallet: 'icbc',
        rechargeCents: 3000,
        thresholdCents: 500,
      );
    await page.open(tester, narrow: true);
    await _waitForImage(tester);
    expect(find.text('合成同学'), findsOneWidget);
    expect(find.text('fixture-id'), findsOneWidget);
    expect(find.text('取码时间 12:08:16'), findsOneWidget);
    expect(find.text('¥23.07'), findsOneWidget);
    final original = page.settings!.encode();
    await tester.tap(find.byTooltip('隐藏余额'));
    await tester.pumpAndSettle();
    expect(find.text('¥23.07'), findsNothing);
    expect(page.settings!.encode(), {...original, 'hideBalance': true});
    await tester.tap(find.text('流水'));
    await tester.pumpAndSettle();
    expect(_image, findsNothing);
    await tester.pump(const Duration(minutes: 1));
    expect(page.service.codes, 1);
    expect(page.service.walletsRead, 0);
    expect(page.service.balancesRead, 0);
    await tester.tap(find.text('付款码'));
    await tester.pump();
    await _waitForImage(tester);
    expect(find.text('¥23.07'), findsNothing);
    await tester.tap(find.byTooltip('显示余额'));
    await tester.pumpAndSettle();
    expect(find.text('¥23.07'), findsOneWidget);
    await tester.tap(find.text('充值'));
    await tester.pumpAndSettle();
    expect(_image, findsNothing);
    expect(page.service.walletsRead, 1);
    expect(page.service.balancesRead, 1);
    expect(find.text('开启校园卡生物验证？'), findsNothing);
  });

  testWidgets('每次成功取码后才安排刷新，手动刷新防重入，失败清码等待重试', (tester) async {
    final page = _Page();
    await page.open(tester);
    await _waitForImage(tester);
    await tester.pump(const Duration(seconds: 14));
    expect(page.service.codes, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(page.service.codes, 2);
    await _waitForImage(tester);
    final pending = Completer<CampusCardPayCode>();
    page.service.readCode = () => pending.future;
    final refresh = find.text('刷新付款码');
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.tap(refresh);
    await tester.pump(const Duration(seconds: 45));
    expect(page.service.codes, 3);
    pending.completeError(StateError('private-fixture'));
    await tester.pumpAndSettle();
    expect(_image, findsNothing);
    expect(find.textContaining('private-fixture'), findsNothing);
    page.setActive(false);
    await tester.pump();
    page.setActive(true);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 2));
    expect(page.service.codes, 3);
    page.service.readCode = () async => _code();
    await tester.tap(find.text('重试'));
    await tester.pump();
    await _waitForImage(tester);
    expect(page.service.codes, 4);
  });

  testWidgets('路由遮挡、切后台与 Shell 隐藏都清码停刷，恢复时重新取码', (tester) async {
    final page = _Page();
    await page.open(tester);
    await _waitForImage(tester);
    final context = tester.element(find.byType(CampusCardView));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('合成弹窗')),
      ),
    );
    await tester.pumpAndSettle();
    expect(_image, findsNothing);
    await tester.pump(const Duration(seconds: 45));
    expect(page.service.codes, 1);
    Navigator.pop(context);
    await tester.pump();
    await _waitForImage(tester);
    expect(page.service.codes, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(_image, findsNothing);
    await tester.pump(const Duration(seconds: 45));
    expect(page.service.codes, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _waitForImage(tester);
    expect(page.service.codes, 3);
    page.setActive(false);
    await tester.pump();
    expect(_image, findsNothing);
    await tester.pump(const Duration(seconds: 45));
    expect(page.service.codes, 3);
    page.setActive(true);
    await tester.pump();
    await _waitForImage(tester);
    expect(page.service.codes, 4);
  });

  testWidgets('快速返回等待在途请求结束，换号后旧请求不覆盖新码', (tester) async {
    final stale = Completer<CampusCardPayCode>();
    final pending = Completer<CampusCardPayCode>();
    final page = _Page();
    page.service.readCode = () => stale.future;
    await page.open(tester);
    await tester.tap(find.text('流水'));
    await tester.pump();
    await tester.tap(find.text('付款码'));
    await tester.pump();
    expect(page.service.codes, 1);
    page.service.readCode = () => pending.future;
    stale.complete(_code('离开前'));
    await tester.pump();
    expect(page.service.codes, 2);
    expect(_image, findsNothing);
    final next = _Service()..readCode = () async => _code('新账号');
    page.bind(next);
    await tester.pump();
    await _waitForImage(tester);
    pending.complete(_code('旧账号'));
    await tester.pumpAndSettle();
    expect(find.text('新账号'), findsOneWidget);
    expect(find.text('旧账号'), findsNothing);
    expect(next.codes, 1);
  });

  testWidgets('流水不推断收支，保留同值交易，失败重试原页，空续页保留前页', (tester) async {
    final page = _Page();
    var fail = true;
    page.service.readPage = (days, index) async {
      if (index == 1) {
        return const CampusCardTrades(
          items: [_meal, _meal, _other],
          hasMore: true,
        );
      }
      if (fail) throw StateError('private-fixture');
      return const CampusCardTrades(items: [], hasMore: false);
    };
    await page.open(tester, tab: CampusCardTab.trades);
    await tester.pumpAndSettle();
    expect(page.service.codes, 0);
    expect(page.service.requests, [(7, 1)]);
    expect(find.text('合成食堂'), findsNWidgets(2));
    expect(find.text('消费'), findsNWidgets(2));
    expect(find.text(_meal.date), findsNWidgets(2));
    expect(find.text('¥12.50'), findsNWidgets(2));
    expect(find.text('余额 ¥23.07'), findsNWidgets(2));
    expect(find.text('补款'), findsOneWidget);
    expect(find.text('-¥0.05'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('补款'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(page.service.requests, [(7, 1), (7, 2), (7, 2)]);
    expect(find.text('加载更多'), findsNothing);
    expect(find.text('补款'), findsOneWidget);
    page.service.readPage = (days, index) async =>
        const CampusCardTrades(items: [], hasMore: false);
    await tester.tap(find.byTooltip('刷新流水'));
    await tester.pumpAndSettle();
    expect(page.service.requests.last, (7, 1));
    expect(find.text('近 7 天暂无交易流水'), findsOneWidget);
  });

  testWidgets('跨北京时间午夜时加载更多从第一页开始，不拼接两个日期范围', (tester) async {
    var now = DateTime.utc(2026, 12, 29, 15, 59);
    final page = _Page();
    page.service.readPage = (_, _) async =>
        const CampusCardTrades(items: [_meal], hasMore: true);
    await withClock(Clock(() => now), () async {
      await page.open(tester, tab: CampusCardTab.trades);
      await tester.pumpAndSettle();
      now = now.add(const Duration(minutes: 2));
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
      expect(page.service.requests, [(7, 1), (7, 1)]);
      expect(find.text(_meal.date), findsOneWidget);
    });
  });

  testWidgets('续页合并后刷新失败保留全部流水，重试成功才替换旧列表', (tester) async {
    final page = _Page();
    page.service.readPage = (days, index) async => index == 1
        ? const CampusCardTrades(items: [_meal], hasMore: true)
        : const CampusCardTrades(items: [_other], hasMore: false);
    await page.open(tester, tab: CampusCardTab.trades);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    page.service.readPage = (days, index) async => throw StateError('合成刷新失败');
    await tester.tap(find.byTooltip('刷新流水'));
    await tester.pumpAndSettle();
    expect(find.text('合成食堂'), findsOneWidget);
    expect(find.text('补款'), findsOneWidget);
    page.service.readPage = (days, index) async =>
        const CampusCardTrades(items: [_other], hasMore: false);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(page.service.requests, [(7, 1), (7, 2), (7, 1), (7, 1)]);
    expect(find.text('合成食堂'), findsNothing);
    expect(find.text('补款'), findsOneWidget);
  });

  testWidgets('切换流水范围从第一页开始，较早范围的迟到结果不能混入', (tester) async {
    final page = _Page();
    final pending = Completer<CampusCardTrades>();
    page.service.readPage = (days, index) async => days == 30
        ? pending.future
        : const CampusCardTrades(items: [_other], hasMore: false);
    await page.open(tester, tab: CampusCardTab.trades, narrow: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('近 30 天'));
    await tester.pump();
    expect(find.text('补款'), findsNothing);
    await tester.ensureVisible(find.text('近 90 天'));
    await tester.pump();
    await tester.tap(find.text('近 90 天'));
    await tester.pumpAndSettle();
    pending.complete(const CampusCardTrades(items: [_meal], hasMore: true));
    await tester.pumpAndSettle();
    expect(page.service.requests, [(7, 1), (30, 1), (90, 1)]);
    expect(find.text('补款'), findsOneWidget);
    expect(find.text('合成食堂'), findsNothing);
  });
}
