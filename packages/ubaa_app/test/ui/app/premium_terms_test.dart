import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubaa_app/platform.dart';
import 'package:ubaa_app/src/host/coordinators/app_service_sync.dart';
import 'package:ubaa_app/src/ui/app/premium_terms.dart';

void main() {
  testWidgets('风险提示可稍后查看，主动知悉只影响本机风险提示，不表示同意隐私政策', (tester) async {
    final key = GlobalKey<NavigatorState>();
    final preferences = MemoryPreferenceValues();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: key, home: const Scaffold()),
    );
    HostAppServiceSync coordinator() => HostAppServiceSync(
      preferences: preferences,
      navigatorKey: key,
      isDisposed: () => false,
      isBackgrounded: () => false,
      onChanged: () {},
    );
    final first = coordinator();
    final deferred = first.showRiskNoticeIfNeeded();
    await tester.pumpAndSettle();
    expect(find.textContaining('切勿重复付款'), findsOneWidget);
    await tester.tap(find.text('下次提醒'));
    await tester.pumpAndSettle();
    await deferred;
    final second = coordinator();
    final confirmed = second.showRiskNoticeIfNeeded();
    await tester.pumpAndSettle();
    await tester.tap(find.text('我已知悉'));
    await tester.pumpAndSettle();
    await confirmed;
    expect(second.privacyAccepted, isFalse);
    final next = coordinator();
    await next.showRiskNoticeIfNeeded();
    await tester.pumpAndSettle();
    expect(find.text('我已知悉'), findsNothing);
    expect(next.privacyAccepted, isFalse);
    first.dispose();
    second.dispose();
    next.dispose();
  });

  testWidgets('下载后可离线阅读风险说明、AGPL 和保留的上游许可', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => uiShowPremiumTerms(context),
              child: const Text('阅读协议'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('阅读协议'));
    await tester.pumpAndSettle();
    expect(find.textContaining('真实校园账号', findRichText: true), findsOneWidget);
    await tester.tap(find.text('AGPL-3.0-only 与第三方声明'));
    await tester.pumpAndSettle();
    final text = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(text, contains('GNU AFFERO GENERAL PUBLIC LICENSE'));
    expect(text, contains('Copyright (c) 2026 StuHelper'));
    expect(text, contains('Copyright (c) 2026 MooreFoss'));
    expect(text, contains('Mozilla Public License'));
  });
}
