import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../shared/dialogs/confirmation.dart';
import '../../theme.dart';
import 'balance.dart';

/// 首页与各标签页的充值入口共用同一笔付款状态，返回或刷新页面不会解除核对要求。
class CampusCardHome {
  CampusCardHome({
    required this.changed,
    required this.readSettings,
    required this.saveSettings,
  });

  static const _unknown = '充值结果待核对。请先查看航财通交费记录，避免重复付款。';

  final VoidCallback changed;
  final Future<CampusCardSettings?> Function() readSettings;
  final Future<void> Function(CampusCardSettings) saveSettings;
  final generation = ValueNotifier(0);
  CampusCardService? service;
  CampusAccountService? _portal;
  CampusCardSettings? settings;
  int? _balance;
  Future<void>? _refresh;
  bool _disposed = false;
  bool paying = false;
  bool needsReview = false;
  String? message;
  UiError? issue;

  bool get supportsQuickRecharge => _portal != null;

  void bind({
    required CampusCardService? service,
    required CampusAccountService? portal,
    required bool reset,
    required bool accountChanged,
  }) {
    if (!reset &&
        identical(this.service, service) &&
        identical(_portal, portal)) {
      return;
    }
    generation.value++;
    this.service = service;
    _portal = portal;
    _balance = null;
    _refresh = null;
    settings = null;
    if (accountChanged) {
      message = null;
      issue = null;
      needsReview = false;
      paying = false;
    } else if (paying) {
      paying = false;
      needsReview = true;
      message = _unknown;
    }
    if (service != null && portal != null) {
      final revision = generation.value;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!_current(revision)) return;
        CampusCardSettings? stored;
        try {
          stored = await readSettings();
        } on Object {
          // 本机偏好不可用时保留手动充值，不启用一键付款。
          return;
        }
        if (!_current(revision) || stored == null || settings != null) return;
        settings = stored;
        changed();
        await refresh();
      });
    }
  }

  void dispose() {
    _disposed = true;
    generation.value++;
    generation.dispose();
  }

  bool _current(int revision) => !_disposed && revision == generation.value;

  Future<void> save(CampusCardSettings value) async {
    final revision = generation.value;
    await saveSettings(value);
    if (!_current(revision)) return;
    settings = value;
    _balance = null;
    changed();
    unawaited(refresh());
  }

  Future<int?> _readBalance(CampusAccountService portal) async {
    try {
      final metrics = await portal.metrics();
      // 本次门户查询可能改判校区，也可能用缓存填补单项超时。
      if (metrics.onlineCardCampus != CampusArea.beijing) return null;
      if (metrics.cardBalance case CampusMetricValue<CampusAmount>(
        :final value,
      ) when value.unit.isEmpty || value.unit == '元') {
        return campusCardCents(value.value);
      }
    } on Object {
      // 只允许本次成功读取的门户余额触发提醒，不回退到快照。
      return null;
    }
    return null;
  }

  Future<void> refresh() {
    final portal = _portal;
    if (service == null ||
        portal == null ||
        settings == null ||
        settings!.thresholdCents == 0 ||
        paying ||
        needsReview) {
      return Future.value();
    }
    if (_refresh case final pending?) return pending;
    final revision = generation.value;
    if (_balance != null) {
      _balance = null;
      changed();
    }
    late final Future<void> pending;
    pending = _readBalance(portal).then((balance) {
      if (!_current(revision) || !identical(_refresh, pending)) return;
      _balance = balance;
      _refresh = null;
      changed();
    });
    _refresh = pending;
    return pending;
  }

  Future<void> recharge(int cents, String wallet) async {
    final service = this.service;
    if (_disposed || service == null || paying || needsReview) return;
    final revision = generation.value;
    paying = true;
    message = null;
    issue = null;
    // 付款前的门户读数和在途查询都不能再次触发快捷充值。
    _balance = null;
    _refresh = null;
    changed();
    try {
      final result = await service.recharge(cents, wallet);
      if (!_current(revision)) return;
      needsReview = result == CampusCardPayment.syncing;
      message = switch (result) {
        CampusCardPayment.paid => '已支付 ¥${campusCardYuan(cents)}。',
        CampusCardPayment.syncing => '已支付 ¥${campusCardYuan(cents)}，等待校园卡同步。',
      };
    } on UiError catch (error) {
      if (!_current(revision)) return;
      issue = error;
      needsReview = error.code == UbaaErrorCode.outcomeUnknown;
      message = needsReview ? _unknown : error.message;
    } on Object {
      if (!_current(revision)) return;
      message = _unknown;
      needsReview = true;
    } finally {
      if (_current(revision)) {
        paying = false;
        changed();
      }
    }
  }

  Future<void> confirmReview(BuildContext context) async {
    final revision = generation.value;
    final reviewed = await uiConfirmIrreversible(
      context,
      title: '已核对交费记录？',
      message: '请先在航财通确认上一笔充值的状态，再决定是否继续充值。',
      action: '已核对',
      generation: generation,
    );
    if (!reviewed || !_current(revision)) return;
    needsReview = false;
    message = null;
    issue = null;
    changed();
    await refresh();
  }

  Widget? reminder(VoidCallback open) {
    if (service == null) return null;
    final settings = this.settings;
    final quick =
        !paying &&
        message == null &&
        settings != null &&
        settings.promptsFor(_balance);
    if (!quick && message == null && !paying) return null;
    return _CardReminder(
      balance: quick ? _balance : null,
      detail: paying
          ? '正在充值…'
          : message ?? campusCardWalletName(settings!.wallet),
      onTap: open,
      action: quick
          ? _quickButton(settings)
          : needsReview
          ? TextButton(onPressed: open, child: const Text('查看'))
          : paying
          ? null
          : IconButton(
              tooltip: '关闭充值提示',
              onPressed: () {
                message = null;
                issue = null;
                changed();
              },
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
    );
  }

  Widget _quickButton(CampusCardSettings settings) {
    final revision = generation.value;
    final cents = settings.rechargeCents;
    final amount = cents % 100 == 0 ? '${cents ~/ 100}' : campusCardYuan(cents);
    return Semantics(
      hint: '直接使用${campusCardWalletName(settings.wallet)}支付',
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        onPressed: () {
          if (_current(revision) &&
              identical(this.settings, settings) &&
              settings.promptsFor(_balance)) {
            unawaited(recharge(cents, settings.wallet));
          }
        },
        child: Text('充值 ¥$amount'),
      ),
    );
  }
}

class _CardReminder extends StatelessWidget {
  const _CardReminder({
    required this.balance,
    required this.detail,
    required this.action,
    required this.onTap,
  });

  final int? balance;
  final String detail;
  final Widget? action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final amount = balance;
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.credit_card_rounded,
                        size: 17,
                        color: amount == null
                            ? colors.primary
                            : UbaaTheme.warning(colors),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          amount == null ? '校园卡充值' : '校园卡余额',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                  if (amount != null) CampusCardAmount(amount, size: 26),
                  Text(
                    detail,
                    style: amount == null
                        ? theme.textTheme.bodyMedium
                        : theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                  ),
                ],
              ),
              ?action,
            ],
          ),
        ),
      ),
    );
  }
}
