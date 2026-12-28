import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../shared/dialogs/scope_boundary.dart';
import '../../theme.dart';
import 'balance.dart';
import 'controls.dart';

Future<bool> confirmCampusRecharge(
  BuildContext context,
  int cents,
  String wallet,
  ValueNotifier<int> generation,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return UiScopeBoundary(
        generation: generation,
        child: AlertDialog(
          title: const Text('确认校园卡充值'),
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CampusCardAmount(cents, size: 34),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Icons.account_balance_outlined,
                      size: 19,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        campusCardWalletName(wallet),
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  '确认后将从此钱包扣款。若有同类未支付订单，会先关闭旧订单再创建新订单。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认充值'),
            ),
          ],
        ),
      );
    },
  );
  return result == true;
}

class QuickRechargeSettings extends StatefulWidget {
  const QuickRechargeSettings({
    super.key,
    required this.wallets,
    required this.current,
  });

  final List<String> wallets;
  final CampusCardSettings? current;

  @override
  State<QuickRechargeSettings> createState() => _QuickRechargeSettingsState();
}

class _QuickRechargeSettingsState extends State<QuickRechargeSettings> {
  late final _threshold = TextEditingController(
    text: campusCardYuan(widget.current?.thresholdCents ?? 1000),
  );
  late final _recharge = TextEditingController(
    text: campusCardYuan(widget.current?.rechargeCents ?? 5000),
  );
  late String? _wallet = widget.wallets.contains(widget.current?.wallet)
      ? widget.current!.wallet
      : widget.wallets.length == 1
      ? widget.wallets.single
      : null;

  @override
  void dispose() {
    _threshold.dispose();
    _recharge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final limit = campusCardCents(_threshold.text);
    final amount = campusCardCents(_recharge.text);
    final wallet = _wallet;
    final current = widget.current;
    final disable = current != null && current.thresholdCents > 0
        ? TextButton(
            onPressed: () => Navigator.pop(
              context,
              CampusCardSettings(
                wallet: current.wallet,
                thresholdCents: 0,
                rechargeCents: current.rechargeCents,
              ),
            ),
            child: const Text('关闭提醒'),
          )
        : null;
    final cancel = TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('取消'),
    );
    if (widget.wallets.isEmpty) {
      return AlertDialog(
        title: const Text('快捷充值设置'),
        content: const Text('关闭首页低余额提醒后，仍会保留原来的快捷充值金额和钱包设置。'),
        actions: [cancel, ?disable],
      );
    }
    final theme = Theme.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(UbaaTheme.controlRadius),
    );
    return AlertDialog(
      title: const Text('快捷充值设置'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 18,
          children: [
            Text(
              '余额低于提醒金额时，首页「待办」会显示快捷充值按钮。设为 0 元可关闭提醒。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            _moneyField(_threshold, '提醒金额', border, limit == null),
            _moneyField(
              _recharge,
              '快捷充值金额',
              border,
              amount == null || amount == 0,
            ),
            DropdownButtonFormField<String>(
              initialValue: wallet,
              decoration: InputDecoration(labelText: '默认数币钱包', border: border),
              isExpanded: true,
              itemHeight: null,
              items: walletMenuItems(widget.wallets),
              onChanged: (value) => setState(() => _wallet = value),
            ),
            Text(
              '点击首页充值按钮会直接扣款，不会自动充值。有同类未支付订单时，会先关闭旧订单。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: UbaaTheme.warning(theme.colorScheme),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (wallet == null) ?disable,
        cancel,
        FilledButton(
          onPressed:
              wallet == null || limit == null || amount == null || amount == 0
              ? null
              : () => Navigator.pop(
                  context,
                  CampusCardSettings(
                    wallet: wallet,
                    thresholdCents: limit,
                    rechargeCents: amount,
                  ),
                ),
          child: const Text('保存'),
        ),
      ],
    );
  }

  Widget _moneyField(
    TextEditingController input,
    String label,
    InputBorder border,
    bool invalid,
  ) {
    return TextField(
      controller: input,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        suffixText: '元',
        errorText: invalid && input.text.isNotEmpty ? '请输入有效金额' : null,
        border: border,
      ),
      onChanged: (_) => setState(() {}),
    );
  }
}
