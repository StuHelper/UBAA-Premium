import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ubaa_domain/ubaa_domain.dart';

import '../../theme.dart';
import 'balance.dart';
import 'controls.dart';
import 'dialogs.dart';

class CampusCardView extends StatefulWidget {
  const CampusCardView({
    super.key,
    required this.service,
    required this.settings,
    required this.paying,
    required this.message,
    required this.needsReview,
    required this.onSave,
    required this.onRecharge,
    required this.onReview,
  });

  final CampusCardService? service;
  final CampusCardSettings? settings;
  final bool paying, needsReview;
  final String? message;
  final Future<void> Function(CampusCardSettings)? onSave;
  final Future<void> Function(int, String) onRecharge;
  final Future<void> Function() onReview;

  @override
  State<CampusCardView> createState() => _CampusCardViewState();
}

class _CampusCardViewState extends State<CampusCardView> {
  final _amount = TextEditingController();
  List<String> _wallets = [];
  String? _selected, _error;
  bool _loading = true;
  bool _confirming = false;
  bool _amountEdited = false;
  bool _walletEdited = false;
  int _revision = 0;
  int _balanceRevision = 0;
  int? _balance;
  bool _balanceLoading = false;
  bool _balanceFailed = false;

  @override
  void initState() {
    super.initState();
    _applySettings();
    unawaited(_load());
    unawaited(_loadBalance());
  }

  @override
  void didUpdateWidget(covariant CampusCardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.service, oldWidget.service)) {
      _balance = null;
      unawaited(_load());
      unawaited(_loadBalance());
    }
    if (!identical(widget.settings, oldWidget.settings)) _applySettings();
  }

  void _applySettings() {
    if (!_amountEdited) {
      _amount.text = campusCardYuan(widget.settings?.rechargeCents ?? 5000);
    }
    if (!_walletEdited && _wallets.contains(widget.settings?.wallet)) {
      _selected = widget.settings?.wallet;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final wallets = await widget.service?.wallets() ?? [];
      if (!mounted || revision != _revision) return;
      setState(() {
        _wallets = wallets;
        if (!wallets.contains(_selected)) {
          _selected = wallets.contains(widget.settings?.wallet)
              ? widget.settings!.wallet
              : wallets.length == 1
              ? wallets.single
              : null;
        }
      });
    } on UiError catch (error) {
      if (mounted && revision == _revision) {
        setState(() => _error = error.message);
      }
    } on Object {
      if (mounted && revision == _revision) {
        setState(() => _error = '暂时无法读取已绑定的钱包。');
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  Future<void> _loadBalance() async {
    final revision = ++_balanceRevision;
    setState(() {
      _balanceLoading = true;
      _balanceFailed = false;
    });
    try {
      final value = await widget.service?.balance();
      if (mounted && revision == _balanceRevision) {
        setState(() => _balance = value);
      }
    } on Object {
      if (mounted && revision == _balanceRevision) {
        setState(() {
          _balance = null;
          _balanceFailed = true;
        });
      }
    } finally {
      if (mounted && revision == _balanceRevision) {
        setState(() => _balanceLoading = false);
      }
    }
  }

  Future<void> _confirm(int cents, String wallet) async {
    setState(() => _confirming = true);
    try {
      final confirmed = await confirmCampusRecharge(context, cents, wallet);
      if (confirmed && mounted) {
        await widget.onRecharge(cents, wallet);
        if (mounted) await _loadBalance();
      }
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  Future<void> _settings() async {
    final saved = await showDialog<CampusCardSettings>(
      context: context,
      builder: (_) =>
          QuickRechargeSettings(wallets: _wallets, current: widget.settings),
    );
    if (saved == null || !mounted) return;
    try {
      await widget.onSave?.call(saved);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('快捷充值设置已保存')));
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未能保存快捷充值设置')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cents = campusCardCents(_amount.text);
    final wallet = _selected;
    final busy = widget.paying || _confirming;
    final ready = !busy && !_loading && _error == null && _wallets.isNotEmpty;
    return ListView(
      padding: UbaaTheme.pageInsets(context, top: 12, bottom: 32),
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CampusCardBalance(
                  cents: _balance,
                  loading: _balanceLoading,
                  failed: _balanceFailed,
                  onRefresh: busy || _balanceLoading ? null : _loadBalance,
                  onSettings: ready && widget.onSave != null ? _settings : null,
                ),
                const SizedBox(height: 24),
                RechargeAmountField(
                  controller: _amount,
                  cents: cents,
                  onChanged: busy
                      ? null
                      : () => setState(() => _amountEdited = true),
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
                if (widget.message case final message?) ...[
                  _PaymentNotice(
                    message: message,
                    needsReview: widget.needsReview,
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.needsReview)
                  OutlinedButton(
                    onPressed: busy ? null : widget.onReview,
                    child: const Text('已核对交费记录'),
                  )
                else
                  FilledButton(
                    key: const ValueKey('campus-card-pay'),
                    onPressed:
                        ready &&
                            cents != null &&
                            cents > 0 &&
                            wallet != null &&
                            _wallets.contains(wallet)
                        ? () => _confirm(cents, wallet)
                        : null,
                    child: Text(
                      widget.paying
                          ? '正在充值…'
                          : cents == null || cents == 0
                          ? '充值'
                          : '充值 ¥${campusCardYuan(cents)}',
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
