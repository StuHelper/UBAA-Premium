import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../shared/dialogs/scope_boundary.dart';
import 'balance.dart';

Future<bool?> offerCampusCardBiometrics(
  BuildContext context,
  ValueNotifier<int> generation,
) => showDialog<bool>(
  context: context,
  builder: (context) => UiScopeBoundary(
    generation: generation,
    child: AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      icon: const Icon(Icons.fingerprint_rounded, size: 36),
      titleTextStyle: Theme.of(context).textTheme.titleLarge,
      title: const Text('开启校园卡生物验证？'),
      content: const Text(
        '付款码可用于真实消费，请勿截图或转发。开启后，充值和出示付款码前需要验证指纹或人脸。可在「支付设置」中单独调整付款码验证。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('暂不开启'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('开启'),
        ),
      ],
    ),
  ),
);

Future<bool> confirmCampusRecharge(
  BuildContext context,
  int cents,
  String wallet,
  ValueNotifier<int> generation, {
  required bool verify,
}) async {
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
                  verify
                      ? '若有同类未支付订单，会先关闭旧订单再创建新订单。'
                      : '确认后将从此钱包扣款。若有同类未支付订单，会先关闭旧订单再创建新订单。',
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
