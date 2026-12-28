import 'package:flutter/material.dart';

import '../../common/state_panel.dart';
import '../../shared/loading.dart';
import '../../theme.dart';
import 'home.dart';
import 'payment.dart';
import 'recharge.dart';
import 'trades.dart';

enum CampusCardTab { payment, trades, recharge }

class CampusCardView extends StatefulWidget {
  const CampusCardView({
    super.key,
    required this.card,
    this.initialTab = CampusCardTab.payment,
    this.active = true,
  });

  final CampusCardHome card;
  final CampusCardTab initialTab;
  final bool active;

  @override
  State<CampusCardView> createState() => _CampusCardViewState();
}

class _CampusCardViewState extends State<CampusCardView> {
  late CampusCardTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    if (card.service == null) {
      return const UiStatePanel(
        icon: Icons.credit_card_off_outlined,
        title: '校园卡暂不可用',
      );
    }
    final visible =
        widget.active &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    final padding = UbaaTheme.pageInsets(context, top: 8, bottom: 4);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520 + padding.horizontal),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: padding,
              child: SegmentedButton<CampusCardTab>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: CampusCardTab.payment,
                    label: Text('付款码'),
                  ),
                  ButtonSegment(value: CampusCardTab.trades, label: Text('流水')),
                  ButtonSegment(
                    value: CampusCardTab.recharge,
                    label: Text('充值'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: card.canChangeTab
                    ? (tabs) => setState(() => _tab = tabs.single)
                    : null,
              ),
            ),
            Expanded(
              // 切走时只保留取码的在途状态，避免快速来回切换并发取码。
              child: IndexedStack(
                key: ValueKey((card, card.generation.value)),
                index: _tab.index,
                sizing: StackFit.expand,
                children: [
                  if (card.settingsLoaded)
                    CampusCardPaymentPane(
                      card: card,
                      selected: _tab == CampusCardTab.payment,
                      active: visible,
                    )
                  else if (_tab != CampusCardTab.payment)
                    const SizedBox.shrink()
                  else if (card.settingsIssue case final issue?)
                    SingleChildScrollView(
                      child: UiStatePanel(
                        icon: Icons.lock_outline,
                        title: '无法读取支付设置',
                        detail: '请重新读取设置后再出示付款码。',
                        error: issue,
                        action: '重新读取设置',
                        onAction: card.loadSettings,
                      ),
                    )
                  else
                    const Center(child: LoadingGlyph(dimension: 28)),
                  _tab == CampusCardTab.trades
                      ? CampusCardTradesPane(card: card)
                      : const SizedBox.shrink(),
                  _tab == CampusCardTab.recharge
                      ? CampusCardRechargePane(card: card)
                      : const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
