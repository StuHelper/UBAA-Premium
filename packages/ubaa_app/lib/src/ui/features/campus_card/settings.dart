import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../common/section.dart';
import '../../shared/dialogs/form_page.dart';
import '../../theme.dart';
import 'controls.dart';

class CampusCardSettingsPage extends StatefulWidget {
  const CampusCardSettingsPage({
    super.key,
    required this.wallets,
    required this.current,
    required this.supportsQuick,
    required this.verify,
    required this.onSave,
  });

  final List<String> wallets;
  final CampusCardSettings? current;
  final bool supportsQuick;
  final Future<bool> Function()? verify;
  final Future<bool> Function(CampusCardSettings) onSave;

  @override
  State<CampusCardSettingsPage> createState() => _CampusCardSettingsPageState();
}

class _CampusCardSettingsPageState extends State<CampusCardSettingsPage> {
  late CampusCardSettings _saved =
      widget.current ?? CampusCardSettings.defaults;
  late CampusCardSettings _value = _saved;
  late final _threshold = TextEditingController(
    text: campusCardYuan(_initialThreshold),
  );
  late final _amount = TextEditingController(
    text: campusCardYuan(_saved.rechargeCents),
  );
  bool _saving = false;
  bool _checking = false;
  bool _editingAmount = false;
  late final AppLifecycleListener _lifecycle;
  bool get _busy => _saving || _checking;

  String? _error;

  int get _initialThreshold =>
      _saved.thresholdCents > 0 ? _saved.thresholdCents : 1000;
  bool get _quick => _value.thresholdCents > 0;
  bool get _verify => widget.verify != null && _value.biometric;
  bool get _skip => _value.skipQuickBiometric;
  String? get _wallet => widget.wallets.contains(_value.wallet)
      ? _value.wallet
      : widget.wallets.length == 1 && _value.wallet == null
      ? widget.wallets.single
      : null;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onInactive: () {
        if (!_checking) _cancelAmount();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _threshold.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _cancelAmount() {
    if (!_editingAmount) return;
    _amount.text = campusCardYuan(_value.rechargeCents);
    setState(() => _editingAmount = false);
  }

  // 草稿不进入偏好写入队列。提交和失焦可先后触发，只验证一次最终金额。
  Future<void> _finishAmount() async {
    if (!mounted || !_editingAmount || _busy) return;
    final cents = campusCardCents(_amount.text);
    if (cents == null || cents == 0 || cents == _value.rechargeCents) {
      _cancelAmount();
      return;
    }
    if (!await _authorize()) {
      if (mounted) _cancelAmount();
      return;
    }
    _editingAmount = false;
    _amount.text = campusCardYuan(cents);
    await _change(_value.copyWith(rechargeCents: cents));
  }

  Future<bool> _authorize() async {
    if (_busy) return false;
    FocusScope.of(context).unfocus();
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final verified = await widget.verify!();
      if (!verified) _error = '已取消验证，设置未更改。';
      return mounted && verified;
    } on Object catch (error) {
      _error = error is UiError ? error.message : '未通过生物验证，设置未更改。';
      return false;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _changeSecurity(CampusCardSettings next) async {
    if (_busy) return;
    _cancelAmount();
    if (await _authorize()) await _change(next);
  }

  // 逐字输入时只排队最新的有效数值。写入失败时恢复最后一次已保存的设置。
  Future<void> _change(CampusCardSettings next) async {
    setState(() {
      _value = next;
      _error = null;
    });
    if (_saving) return;
    _saving = true;
    try {
      while (!identical(_saved, _value)) {
        final pending = _value;
        final saved = await widget.onSave(pending);
        if (!mounted) return;
        if (!saved) {
          _error = '设置已失效，请重新打开。';
          break;
        }
        _saved = pending;
      }
    } on Object catch (error) {
      _error = error is UiError ? error.message : '更改未保存，请稍后再试。';
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          if (_error != null) {
            _value = _saved;
            _threshold.text = campusCardYuan(_initialThreshold);
            _amount.text = campusCardYuan(_saved.rechargeCents);
          }
        });
      }
    }
  }

  void _toggleQuick(bool enabled) {
    if (_busy) return;
    _cancelAmount();
    if (enabled && _wallet == null) {
      setState(() => _error = '请先选择默认数币钱包。');
      return;
    }
    final limit = campusCardCents(_threshold.text);
    if (limit == null || limit == 0) {
      _threshold.text = campusCardYuan(_initialThreshold);
    }
    _amount.text = campusCardYuan(_value.rechargeCents);
    unawaited(
      _change(
        _value.copyWith(
          wallet: enabled ? _wallet : null,
          thresholdCents: enabled ? campusCardCents(_threshold.text)! : 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final configurable = widget.supportsQuick && widget.wallets.isNotEmpty;
    final close = _busy ? null : () => Navigator.maybePop(context);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          leading: uiInDialogPage(context)
              ? CloseButton(onPressed: close)
              : BackButton(onPressed: close),
          title: const Text('支付设置'),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: UbaaTheme.narrowPageMaxWidth,
              ),
              child: ListView(
                padding: UbaaTheme.pageInsets(context, top: 8, bottom: 32),
                children: [
                  if (widget.verify != null) ...[
                    const UiSectionTitle('支付安全'),
                    UiEntryList(
                      maxColumns: 1,
                      dividerIndent: 16,
                      children: [
                        SwitchListTile(
                          title: const Text('使用生物验证'),
                          subtitle: const Text('充值前验证指纹或人脸，默认同时保护付款码'),
                          value: _verify,
                          onChanged: _busy
                              ? null
                              : (enabled) => _changeSecurity(
                                  _value.copyWith(biometric: enabled),
                                ),
                        ),
                        SwitchListTile(
                          title: const Text('出示付款码前验证'),
                          subtitle: const Text('每次进入付款码页时验证，刷新时无需重复验证'),
                          value: _value.verifyPayCode,
                          onChanged: _busy || !_verify
                              ? null
                              : (enabled) => _changeSecurity(
                                  _value.copyWith(
                                    skipPayCodeBiometric: !enabled,
                                  ),
                                ),
                        ),
                        if (widget.supportsQuick)
                          SwitchListTile(
                            title: const Text('首页快捷充值跳过验证'),
                            value: _skip,
                            onChanged: _busy || !_verify || !_quick
                                ? null
                                : (enabled) => _changeSecurity(
                                    _value.copyWith(
                                      skipQuickBiometric: enabled,
                                    ),
                                  ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (widget.supportsQuick || _quick) ...[
                    const UiSectionTitle('首页快捷充值'),
                    UiEntryList(
                      maxColumns: 1,
                      dividerIndent: 16,
                      children: [
                        SwitchListTile(
                          title: const Text('低余额提醒'),
                          subtitle: Text(
                            !widget.supportsQuick
                                ? '仅北京校区的在线余额支持提醒'
                                : widget.wallets.isEmpty
                                ? '暂无可用钱包，请检查钱包绑定'
                                : '低余额只提醒。点击首页充值按钮后不再确认金额，可能直接扣款。',
                          ),
                          value: _quick,
                          onChanged: _busy || (!configurable && !_quick)
                              ? null
                              : _toggleQuick,
                        ),
                        if (configurable) _walletRow(context),
                        if (_quick && configurable) ...[
                          _moneyRow(
                            '提醒金额',
                            _threshold,
                            (v) => _value.copyWith(thresholdCents: v),
                          ),
                          _moneyRow(
                            '快捷充值金额',
                            _amount,
                            (v) => _value.copyWith(rechargeCents: v),
                          ),
                        ],
                      ],
                    ),
                    if (_quick && _wallet != null)
                      _note(
                        '使用${campusCardWalletName(_wallet!)}充值 ¥${campusCardYuan(_value.rechargeCents)}。'
                        '${_verify && !_skip ? "验证后扣款" : "点击即扣款"}，同类待付订单会先关闭。',
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: _error == null
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _note(String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _walletRow(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _wallet,
          isExpanded: true,
          itemHeight: null,
          hint: const Text('选择默认数币钱包'),
          icon: const Icon(Icons.chevron_right_rounded),
          borderRadius: BorderRadius.circular(UbaaTheme.controlRadius),
          items: walletMenuItems(widget.wallets),
          selectedItemBuilder: (_) => [
            for (final wallet in widget.wallets)
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    Text('默认钱包', style: theme.textTheme.bodyLarge),
                    Text(
                      campusCardWalletName(wallet),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: _busy
              ? null
              : (wallet) {
                  if (wallet != null && wallet != _value.wallet) {
                    unawaited(_change(_value.copyWith(wallet: wallet)));
                  }
                },
        ),
      ),
    );
  }

  Widget _moneyRow(
    String label,
    TextEditingController controller,
    CampusCardSettings Function(int) update,
  ) {
    final protected = _verify && controller == _amount;
    if (protected && !_editingAmount) {
      final amount = _value.rechargeCents;
      return ListTile(
        title: Text(label),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${campusCardYuan(amount)} 元',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
        onTap: _busy
            ? null
            : () {
                if (_busy) return;
                controller.text = campusCardYuan(amount);
                controller.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: controller.text.length,
                );
                setState(() {
                  _editingAmount = true;
                  _error = null;
                });
              },
      );
    }
    final invalid = (campusCardCents(controller.text) ?? 0) == 0;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (!focused && protected) unawaited(_finishAmount());
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodyLarge),
            ),
            Expanded(
              child: Semantics(
                label: label,
                child: TextField(
                  key: ObjectKey(controller),
                  controller: controller,
                  autofocus: protected,
                  readOnly: _checking,
                  textInputAction: TextInputAction.done,
                  onSubmitted: protected ? (_) => _finishAmount() : null,
                  onTapOutside: protected ? (_) => _finishAmount() : null,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textAlign: TextAlign.end,
                  decoration: InputDecoration(
                    hintText: '0.00',
                    suffixText: ' 元',
                    errorText: invalid ? '金额无效，未保存' : null,
                    errorMaxLines: 3,
                    border: InputBorder.none,
                  ),
                  onChanged: (text) {
                    if (_checking) return;
                    final value = campusCardCents(text);
                    if (protected || value == null || value == 0) {
                      setState(() {});
                    } else {
                      unawaited(_change(update(value)));
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
