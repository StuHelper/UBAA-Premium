import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../shared/dialogs/form_page.dart';
import '../theme.dart';

const premiumTermsVersion = '1';
const _legal = 'packages/ubaa_app/assets/legal';

/// 知悉提示与隐私同意、支付授权相互独立。暂不记录不限制软件使用。
Future<bool> uiShowPremiumRiskNotice(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        icon: const Icon(Icons.info_outline_rounded),
        title: const Text('使用风险提示'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'UBAA Premium 是非官方第三方工具。签到、选退课和支付等操作会影响真实账号，请核对操作内容和结果。',
            ),
            const SizedBox(height: 12),
            Text(
              '付款码可用于消费，点击首页快捷充值可能直接扣款。结果不明时请先核对账单，切勿重复付款。',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text('软件按现状提供。请自行评估使用风险，依法不得免除的责任不受影响。'),
            TextButton(
              onPressed: () => uiShowPremiumTerms(context),
              child: const Text('查看用户协议与风险承担声明'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('下次提醒'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('我已知悉'),
          ),
        ],
      ),
    ) ??
    false;

Future<void> uiShowPremiumTerms(BuildContext context) => showUiPage<void>(
  context,
  fixedHeight: true,
  builder: (_) => const _LegalPage(),
);

class _LegalPage extends StatefulWidget {
  const _LegalPage({this.notices = false});
  final bool notices;

  @override
  State<_LegalPage> createState() => _LegalPageState();
}

class _LegalPageState extends State<_LegalPage> {
  late final _document = rootBundle
      .load('$_legal/${widget.notices ? "notices.txt" : "user-agreement.md"}')
      .then(
        (data) => utf8.decode(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.notices ? '许可与第三方声明' : '用户协议与风险承担声明')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: UbaaTheme.pageInsets(context, top: 8, bottom: 24),
          children: [
            if (widget.notices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.extension_outlined),
                title: const Text('Flutter 与 Dart 依赖许可'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'UBAA Premium',
                  applicationLegalese: '© 2026 StuHelper · Premium 自有新增内容',
                ),
              )
            else ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.balance_outlined),
                title: const Text('AGPL-3.0-only 与第三方声明'),
                subtitle: const Text(
                  '© 2026 StuHelper · Premium 自有新增内容。可依许可修改和再分发，软件按现状提供。',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showUiPage<void>(
                  context,
                  fixedHeight: true,
                  builder: (_) => const _LegalPage(notices: true),
                ),
              ),
              const Divider(),
            ],
            FutureBuilder<String>(
              future: _document,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text('无法读取随附文件，请前往“关于”中的开源项目查看对应版本。');
                }
                final text = snapshot.data;
                if (text == null) return const LinearProgressIndicator();
                if (widget.notices) {
                  return SelectableText(text, style: theme.textTheme.bodySmall);
                }
                return SelectionArea(
                  child: MarkdownBody(
                    data: text.startsWith('# ')
                        ? text.substring(text.indexOf('\n') + 1)
                        : text,
                    styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                      h1: theme.textTheme.titleLarge,
                      h2: theme.textTheme.titleMedium,
                      p: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                      blockSpacing: 14,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
