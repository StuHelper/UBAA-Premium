import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/ubaa_app.dart';
import 'package:ubaa_app/src/bridge/features/campus_card.dart';
import 'package:ubaa_app/src/host/coordinators/telemetry_recorder.dart';
import 'package:ubaa_app/src/session/session_services.dart';
import 'package:ubaa_bindings/ubaa_bindings.dart' as frb;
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

final class _NativeCard extends Fake implements frb.BridgeClient {
  static const bank = 'private-wallet';
  static const failure = frb.BridgeError(
    code: frb.BridgeErrorCode.outcomeUnknown,
    kind: frb.ErrorKind.upstream,
    retryable: false,
    resolvedRoute: ConnectionMode.direct,
    message: 'private-order',
    diagnosticJson:
        '{"source":"crates/ubaa_core/src/features/campus_card/mod.rs:57","stage":"confirmation","reason":"bill_mismatch","status":200,"wallet":"private-wallet","money":"private-amount"}',
  );

  @override
  Future<List<String>> campusCardWallets() async => [bank];

  @override
  Future<int> campusCardBalance() async => throw const frb.BridgeError(
    code: frb.BridgeErrorCode.timeout,
    kind: frb.ErrorKind.network,
    retryable: true,
    message: 'private-balance',
    resolvedRoute: ConnectionMode.direct,
  );

  @override
  Future<CampusCardPayment> campusCardRecharge({
    required int cents,
    required String wallet,
  }) async => throw failure;
}

final class _BoundClient extends FakeBridgeSessionClient {
  @override
  final campusCard = LiveCampusCardService(_NativeCard());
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
    final issueId = session.diagnostics.recent.single.issueId;
    expect(
      session.diagnostics.issue(issueId)?.operation,
      DiagnosticOperation.campusCardRecharge,
    );
    expect(session.diagnostics.issue(issueId)?.route, isNull);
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

  test('原生余额和付款错误经会话进入当前账号诊断，保留核对原因且不上传支付信息', () async {
    final storage = MemoryPreferenceValues();
    final log = LocalDiagnostics(storage: storage)
      ..bindAccount('private-account');
    await log.flushed;
    final sink = MockTelemetryClient();
    final reported = <UiError>[];
    final service = SessionServices(
      _BoundClient(),
      log,
      () => true,
      reported.add,
      <T>(Future<T> f) => f,
      HostTelemetryRecorder(log)..connect(sink),
    ).campusCard!;
    await expectLater(service.balance(), throwsA(issue(UbaaErrorCode.timeout)));
    await expectLater(
      service.recharge(12345, _NativeCard.bank),
      throwsA(issue(UbaaErrorCode.outcomeUnknown)),
    );
    expect(reported, hasLength(2));
    expect(reported.last.retryable, isFalse);
    expect(reported.last.message, isNot(contains('private-')));
    final id = reported.last.issueId!;
    expect(log.recent, hasLength(2));
    expect(log.issue(reported.first.issueId!)!.event['cause'], 'network');
    final summary = log.formatSummaryText(id);
    expect(summary, contains('bill_mismatch'));
    expect(summary, isNot(contains('private-')));
    final report = log.exportText(issueId: id);
    final row = (jsonDecode(report)['events'] as List).single;
    expect(row['operation'], 'campusCardRecharge');
    expect(row['feature'], 'campus_card');
    expect(row['code'], 'outcome_unknown');
    expect(row['cause'], 'upstream');
    expect(row['route'], 'direct');
    expect(row['latency_ms'], isNonNegative);
    expect(row['diagnostic']['status'], 200);
    expect(report, isNot(contains('private-')));
    expect(sink.events, isEmpty);
    await log.flushed;
    expect(
      await storage.read('ubaa.diagnostics.v3'),
      isNot(contains('private-')),
    );
    final restored = LocalDiagnostics(storage: storage)
      ..bindAccount('other-account');
    await restored.flushed;
    expect(restored.issue(id), isNull);
    restored.bindAccount('private-account');
    await restored.flushed;
    expect(restored.issue(id)?.event['feature'], 'campus_card');
    expect(restored.formatSummaryText(id), contains('bill_mismatch'));
    expect(restored.exportText(), isNot(contains('private-')));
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
