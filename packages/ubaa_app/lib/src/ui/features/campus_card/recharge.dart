import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../common/error_card.dart' show uiErrorDetailsAction;
import '../../shared/dialogs/form_page.dart';
import '../../shared/dialogs/scope_boundary.dart';
import '../../theme.dart';
import 'balance.dart';
import 'controls.dart';
import 'dialogs.dart';
import 'home.dart';
import 'settings.dart';

class CampusCardRechargePane extends StatefulWidget {
  const CampusCardRechargePane({super.key, required this.card});

  final CampusCardHome card;

  @override
  State<CampusCardRechargePane> createState() => _CampusCardRechargePaneState();
}

class _CampusCardRechargePaneState extends State<CampusCardRechargePane> {
  final _amount = TextEditingController();
  List<String> _wallets = [];
  String? _selected;
  UiError? _error, _balanceError;
  CampusCardSettings? _appliedSettings;
  CampusCardHome get _card => widget.card;
  bool _loading = true;
  bool _dialogBusy = false;
  bool _amountEdited = false;
  bool _walletEdited = false;
  int _balanceRevision = 0;
  int? _balance;
  bool _balanceLoading = false;

  @override
  void initState() {
    super.initState();
    _applySettings();
    unawaited(_load());
    unawaited(_loadBalance());
  }

  @override
  void didUpdateWidget(covariant CampusCardRechargePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(_appliedSettings, _card.settings)) _applySettings();
  }

  void _applySettings() {
    _appliedSettings = _card.settings;
    if (!_amountEdited) {
      _amount.text = campusCardYuan(_appliedSettings?.rechargeCents ?? 5000);
    }
    if (!_walletEdited && _wallets.contains(_appliedSettings?.wallet)) {
      _selected = _appliedSettings?.wallet;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final wallets = await _card.service!.wallets();
      if (!mounted) return;
      _wallets = wallets;
      if (!wallets.contains(_selected)) {
        _selected = wallets.contains(_card.settings?.wallet)
            ? _card.settings!.wallet
            : wallets.length == 1
            ? wallets.single
            : null;
      }
    } on Object catch (error) {
      if (!mounted) return;
      _error = error is UiError
          ? error
          : const UiError(
              code: UbaaErrorCode.internalError,
              title: '钱包查询失败',
              message: '暂时无法读取已绑定的钱包。',
            );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadBalance() async {
    final revision = ++_balanceRevision;
    final generation = _card.generation.value;
    setState(() {
      _balanceLoading = true;
      _balanceError = null;
    });
    try {
      final value = await _card.service!.balance();
      if (!mounted ||
          revision != _balanceRevision ||
          generation != _card.generation.value) {
        return;
      }
      _balance = value;
      _card.observeRechargeBalance(value);
    } on Object catch (error) {
      if (!mounted || revision != _balanceRevision) return;
      _balance = null;
      _balanceError = error is UiError
          ? error
          : const UiError(
              code: UbaaErrorCode.internalError,
              title: '余额查询失败',
              message: '暂时无法读取航财通余额。',
            );
    } finally {
      if (mounted && revision == _balanceRevision) {
        setState(() => _balanceLoading = false);
      }
    }
  }

  Future<void> _confirm(int cents, String wallet) async {
    if (_dialogBusy || !_card.canPay) return;
    final revision = _card.generation.value;
    setState(() => _dialogBusy = true);
    try {
      final confirmed = await confirmCampusRecharge(
        context,
        cents,
        wallet,
        _card.generation,
        verify:
            _card.supportsBiometrics &&
            (_card.settings?.requiresVerification(quick: false) ?? false),
      );
      if (!mounted || !confirmed || revision != _card.generation.value) return;
      await _card.recharge(cents, wallet);
      if (mounted && revision == _card.generation.value) await _loadBalance();
    } finally {
      if (mounted) setState(() => _dialogBusy = false);
    }
  }

  Future<void> _settings() async {
    if (_dialogBusy) return;
    final revision = _card.generation.value;
    setState(() => _dialogBusy = true);
    try {
      final previous = _card.settings;
      await showUiPage<void>(
        context,
        fixedHeight: true,
        dismissible: false,
        builder: (_) => UiScopeBoundary(
          generation: _card.generation,
          child: CampusCardSettingsPage(
            verify: _card.supportsBiometrics ? _card.verifySettings : null,
            wallets: _error == null ? _wallets : const [],
            current: _card.settings,
            supportsQuick: _card.supportsQuickRecharge,
            onSave: _card.save,
          ),
        ),
      );
      if (mounted &&
          revision == _card.generation.value &&
          !identical(previous, _card.settings)) {
        unawaited(_card.refresh());
      }
    } finally {
      if (mounted) setState(() => _dialogBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cents = campusCardCents(_amount.text);
    final wallet = _selected;
    final busy = _card.paying || _card.clearing || _dialogBusy;
    final ready = !busy && !_loading && _error == null && _wallets.isNotEmpty;
    return SingleChildScrollView(
      padding: UbaaTheme.pageInsets(context, top: 12, bottom: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CampusCardBalance(
            cents: _balance,
            loading: _balanceLoading,
            error: _balanceError,
            onRefresh: busy || _balanceLoading ? null : _loadBalance,
            onSettings:
                !busy &&
                    _card.settingsReady &&
                    (_card.supportsBiometrics || _card.supportsQuickRecharge)
                ? _settings
                : null,
          ),
          if (_card.settingsIssue case final error?) ...[
            const SizedBox(height: 12),
            const _PaymentNotice(
              message: '暂时无法读取支付设置，重新读取后才能付款。',
              needsReview: false,
            ),
            TextButton(
              onPressed: _card.loadSettings,
              child: const Text('重新读取设置'),
            ),
            if (uiErrorDetailsAction(context, error) case final details?)
              TextButton(onPressed: details, child: const Text('错误详情')),
          ],
          const SizedBox(height: 24),
          RechargeAmountField(
            controller: _amount,
            cents: cents,
            onChanged: busy ? null : () => setState(() => _amountEdited = true),
          ),
          const SizedBox(height: 12),
          RechargeWallet(
            wallets: _wallets,
            selected: wallet,
            loading: _loading,
            error: _error,
            onRefresh: _loading || busy ? null : _load,
            onChanged: busy
                ? null
                : (value) => setState(() {
                    _walletEdited = true;
                    _selected = value;
                  }),
          ),
          const SizedBox(height: 24),
          if (_card.message case final message?) ...[
            _PaymentNotice(message: message, needsReview: _card.needsReview),
            if (uiErrorDetailsAction(context, _card.issue) case final details?)
              TextButton(onPressed: details, child: const Text('错误详情')),
            const SizedBox(height: 12),
          ],
          if (_card.needsReview)
            OutlinedButton(
              onPressed: busy ? null : () => _card.confirmReview(context),
              child: const Text('已核对交费记录'),
            )
          else
            FilledButton(
              key: const ValueKey('campus-card-pay'),
              onPressed:
                  _card.canPay &&
                      ready &&
                      cents != null &&
                      cents > 0 &&
                      wallet != null &&
                      _wallets.contains(wallet)
                  ? () => _confirm(cents, wallet)
                  : null,
              child: Text(
                _card.paying
                    ? _card.progress
                    : cents == null || cents == 0
                    ? '充值'
                    : '充值 ¥${campusCardYuan(cents)}',
              ),
            ),
        ],
      ),
    );
  }
}

class _PaymentNotice extends StatelessWidget {
  const _PaymentNotice({required this.message, required this.needsReview});

  final String message;
  final bool needsReview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = needsReview
        ? UbaaTheme.warning(colors)
        : colors.onSurfaceVariant;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            needsReview
                ? Icons.pending_actions_rounded
                : Icons.info_outline_rounded,
            size: 20,
            color: accent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: TextStyle(color: accent)),
          ),
        ],
      ),
    );
  }
}
