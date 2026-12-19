import 'package:flutter/material.dart';
import 'package:ubaa_domain/ubaa_domain.dart';

import '../../theme.dart';

class RechargeAmountField extends StatelessWidget {
  const RechargeAmountField({
    super.key,
    required this.controller,
    required this.cents,
    required this.onChanged,
  });

  final TextEditingController controller;
  final int? cents;
  final VoidCallback? onChanged;
  static const _presets = [1000, 2000, 5000, 10000];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final invalid = controller.text.isNotEmpty && (cents == null || cents == 0);
    final amountStyle = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('充值金额', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final columns = box.maxWidth >= 300 * scale ? 4 : 2;
            final width = (box.maxWidth - (columns - 1) * 8) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in _presets)
                  SizedBox(width: width, child: _preset(context, preset)),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        TextField(
          enabled: onChanged != null,
          controller: controller,
          onChanged: (_) => onChanged?.call(),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          style: amountStyle,
          decoration: InputDecoration(
            labelText: '自定义金额（元）',
            labelStyle: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
            floatingLabelBehavior: FloatingLabelBehavior.always,
            prefixText: '¥ ',
            prefixStyle: amountStyle,
            hintText: '0.00',
            hintStyle: amountStyle?.copyWith(color: colors.outline),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空金额',
                    icon: const Icon(Icons.cancel_rounded, size: 18),
                    onPressed: onChanged == null
                        ? null
                        : () {
                            controller.clear();
                            onChanged!();
                          },
                  ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(UbaaTheme.controlRadius),
            ),
            errorMaxLines: 3,
            errorText: invalid ? '请输入大于 0 且最多两位小数的金额' : null,
          ),
        ),
      ],
    );
  }

  Widget _preset(BuildContext context, int preset) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = cents == preset;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          backgroundColor: selected ? colors.primaryContainer : null,
          foregroundColor: selected
              ? colors.onPrimaryContainer
              : colors.onSurface,
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
          textStyle: theme.textTheme.titleMedium?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        onPressed: onChanged == null
            ? null
            : () {
                FocusScope.of(context).unfocus();
                controller.text = campusCardYuan(preset);
                onChanged!();
              },
        child: Text('¥${preset ~/ 100}'),
      ),
    );
  }
}

class RechargeWallet extends StatelessWidget {
  const RechargeWallet({
    super.key,
    required this.wallets,
    required this.selected,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onChanged,
  });

  final List<String> wallets;
  final String? selected, error;
  final bool loading;
  final VoidCallback? onRefresh;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('数币钱包', style: theme.textTheme.titleMedium)),
            IconButton(
              tooltip: '刷新已绑定钱包',
              color: colors.onSurfaceVariant,
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          ],
        ),
        if (loading)
          const LinearProgressIndicator()
        else if (error case final message?)
          Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.error),
          )
        else if (wallets.isEmpty)
          const Text('未找到可用的数币钱包，请先在航财通绑定。')
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.account_balance_outlined,
                    color: colors.onSurfaceVariant,
                    size: 21,
                  ),
                  const SizedBox(width: 12),
                  if (wallets.length == 1) ...[
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          campusCardWalletName(wallets.single),
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                    Icon(Icons.check_rounded, color: colors.primary, size: 20),
                  ] else
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: wallets.contains(selected) ? selected : null,
                          isExpanded: true,
                          itemHeight: null,
                          borderRadius: BorderRadius.circular(
                            UbaaTheme.controlRadius,
                          ),
                          hint: const Text('选择本次支付的钱包'),
                          icon: Icon(
                            Icons.expand_more_rounded,
                            color: colors.onSurfaceVariant,
                          ),
                          style: theme.textTheme.bodyLarge,
                          items: walletMenuItems(wallets),
                          onChanged: onChanged,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

List<DropdownMenuItem<String>> walletMenuItems(List<String> wallets) => [
  for (final code in wallets)
    DropdownMenuItem(value: code, child: Text(campusCardWalletName(code))),
];
