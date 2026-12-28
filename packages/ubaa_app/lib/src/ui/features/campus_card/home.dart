import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../../store/resource_keys.dart';
import '../../../store/resource_slot.dart';
import '../../shared/dialogs/confirmation.dart';
import '../../shared/feedback.dart';
import '../../theme.dart';
import 'balance.dart';
import 'dialogs.dart';

/// 首页与各标签页的充值入口共用同一笔付款状态，返回或刷新页面不会解除核对要求。
class CampusCardHome {
  CampusCardHome({
    required this.changed,
    required this.readSettings,
    required this.canOfferBiometrics,
    required this.saveSettings,
    required this.readReview,
    required this.saveReview,
    required this.now,
    required this.metricsSlot,
  });

  static const _unknown = '充值结果待核对。请先查看航财通交费记录，避免重复付款。';

  final VoidCallback changed;
  final Future<CampusCardSettings?> Function() readSettings;
  final Future<bool> Function() canOfferBiometrics;
  CampusCardVerifier? _verify;
  bool get supportsBiometrics => _verify != null;
  final Future<void> Function(CampusCardSettings) saveSettings;
  final Future<bool> Function() readReview;
  final Future<void> Function(bool) saveReview;
  final DateTime Function() now;
  final ResourceSlot<CampusMetrics>? Function() metricsSlot;
  final generation = ValueNotifier(0);
  // 弹窗和门户读取随服务重绑失效，已发起的付款只随账号失效。
  int _accountRevision = 0;
  ValueListenable<CampusAccountOverview>? _overview;
  (CampusMetrics?, bool)? _observed;
  DateTime? _discardThrough;
  DateTime? _latestMetricAt;
  DateTime? _expiresAt;
  Timer? _expiry;
  int _readingRevision = 0;
  CampusCardService? service;
  CampusAccountService? _portal;
  CampusCardSettings? settings;
  int? _balance;
  UiError? settingsIssue;
  bool _settingsReady = false;
  Future<void>? _restoring;
  bool _saving = false;
  bool _changingProtection = false;
  bool get settingsLoaded =>
      _settingsReady && settingsIssue == null && !_changingProtection;
  bool get settingsReady => settingsLoaded && !_saving;
  bool _reviewReady = false;
  bool clearing = false;
  bool get canPay =>
      settingsReady && _reviewReady && !needsReview && !paying && !clearing;
  bool get canChangeTab => !paying && !_changingProtection;
  Completer<void>? _issuing;
  Future<void>? _refresh;
  bool _disposed = false;
  bool paying = false;
  bool _verifying = false;
  String get progress => _verifying ? '正在验证身份…' : '正在充值…';
  bool needsReview = false;
  String? message;
  UiError? issue;

  bool get supportsQuickRecharge => _portal != null;
  bool get _stale => metricsSlot()?.value.stale ?? false;

  void bind({
    required CampusCardVerifier? verify,
    required CampusCardService? service,
    required CampusAccountService? portal,
    required ValueListenable<CampusAccountOverview>? overview,
    required bool reset,
    required bool accountChanged,
  }) {
    _verify = verify;
    final activeOverview = portal != null && service != null ? overview : null;
    if (!reset &&
        !accountChanged &&
        identical(this.service, service) &&
        identical(_overview, activeOverview) &&
        identical(_portal, portal)) {
      return;
    }
    generation.value++;
    this.service = service;
    _portal = portal;
    _overview?.removeListener(_overviewChanged);
    _overview = activeOverview;
    _overview?.addListener(_overviewChanged);
    _observed = null;
    _invalidateBalance();
    _refresh = null;
    settings = null;
    settingsIssue = null;
    _settingsReady = false;
    if (accountChanged) {
      _accountRevision++;
      _discardThrough = null;
      _latestMetricAt = null;
      _reviewReady = false;
      message = null;
      issue = null;
      needsReview = false;
      paying = false;
      _verifying = false;
      _saving = false;
      _changingProtection = false;
      _issuing = null;
      clearing = false;
    }
    if (service != null) {
      final revision = generation.value;
      _restoring = WidgetsBinding.instance.endOfFrame.then((_) async {
        if (_current(revision)) await _restore(revision);
      });
    }
  }

  Future<void> _restore(int revision) async {
    // 详情页不依赖门户余额，校区未知或没有快捷设置也必须读取核对标记。
    if (!_reviewReady) {
      try {
        final pending = await readReview();
        if (!_current(revision)) return;
        needsReview = pending;
        if (pending) message = _unknown;
      } on Object catch (error) {
        if (!_current(revision)) return;
        _reviewFailure(error, '无法读取上次充值状态。请先核对航财通交费记录。');
      }
      _reviewReady = true;
      changed();
    }
    await loadSettings();
  }

  // 详情页也需要验证策略。读取失败或尚未完成时不能按默认关闭处理。
  Future<void> loadSettings() async {
    final revision = generation.value;
    settingsIssue = null;
    _settingsReady = false;
    changed();
    try {
      final stored = await readSettings();
      if (!_current(revision)) return;
      settings = stored;
    } on Object catch (error) {
      if (!_current(revision)) return;
      settingsIssue = error is UiError
          ? error
          : const UiError(
              code: UbaaErrorCode.internalError,
              title: '无法读取支付设置',
              message: '请重新读取支付设置后再付款。',
            );
    }
    _settingsReady = true;
    changed();
    // 进入校园卡只需要本机验证策略，不必等待门户余额刷新。
    unawaited(refresh());
  }

  /// 首次选择在原页面完成，只有明确选择并保存成功后才允许跳转。
  Future<bool> prepareEntry(
    BuildContext context,
    bool Function() current,
  ) async {
    if (!supportsBiometrics || settings?.hasBiometricChoice == true) {
      return true;
    }
    try {
      if (!await canOfferBiometrics()) return true;
      if (!current()) return false;
      if (service == null) {
        if (context.mounted) UbaaFeedback.show(context, '校园卡暂不可用，请稍后重试');
        return false;
      }
      if (settingsIssue != null) {
        await loadSettings();
      } else if (!_settingsReady) {
        await _restoring;
      }
      if (!context.mounted || !current()) return false;
      if (settingsIssue case final issue?) {
        UbaaFeedback.showError(context, '无法读取支付设置，请重试', issue);
        return false;
      }
      if (!settingsReady) return false;
      final value = settings ?? CampusCardSettings.defaults;
      if (value.hasBiometricChoice) return true;
      final enable = await offerCampusCardBiometrics(context, generation);
      if (enable == null || !current()) return false;
      if (enable && !await verifySettings()) return false;
      if (!current()) return false;
      return await save(value.copyWith(biometric: enable));
    } on Object catch (error) {
      if (context.mounted && current()) {
        UbaaFeedback.showError(context, '未能完成校园卡生物验证设置', error);
      }
      return false;
    }
  }

  void dispose() {
    _disposed = true;
    _overview?.removeListener(_overviewChanged);
    _expiry?.cancel();
    generation.value++;
    generation.dispose();
  }

  bool _current(int revision) => !_disposed && revision == generation.value;
  bool _sameAccount(int revision) => !_disposed && revision == _accountRevision;

  Future<bool> verifySettings() async {
    final revision = generation.value;
    if (!settingsReady || paying || clearing) return false;
    return await _verify?.call(CampusCardVerification.settings) == true &&
        _current(revision);
  }

  Future<bool> verifyPayCode() async {
    final revision = generation.value;
    if (!settingsLoaded || _verify == null) {
      throw const UiError(
        code: UbaaErrorCode.businessUnavailable,
        title: '无法验证身份',
        message: '暂时无法使用校园卡生物验证。',
      );
    }
    return await _verify!(CampusCardVerification.payCode) && _current(revision);
  }

  // 旧页面可能已销毁，但取码 POST 仍在途。只等它结束，绝不复用旧码。
  Future<CampusCardPayCode?> requestCode(bool Function() visible) async {
    while (_issuing != null) {
      await _issuing!.future;
    }
    if (!visible() || !settingsLoaded || service == null) return null;
    final attempt = _issuing = Completer<void>();
    try {
      return await service!.payCode();
    } finally {
      if (identical(_issuing, attempt)) _issuing = null;
      attempt.complete();
    }
  }

  Future<bool> save(CampusCardSettings value) async {
    if (!settingsReady || paying || clearing) return false;
    final revision = generation.value;
    final account = _accountRevision;
    _saving = true;
    _changingProtection =
        value.verifyPayCode != (settings?.verifyPayCode ?? false);
    if (_changingProtection) changed();
    try {
      await saveSettings(value);
      if (!_current(revision)) return false;
      final previous = settings;
      settings = value;
      if (previous?.thresholdCents != value.thresholdCents ||
          previous?.wallet != value.wallet ||
          previous?.rechargeCents != value.rechargeCents) {
        _invalidateBalance();
        _refresh = null;
      }
    } finally {
      if (_sameAccount(account)) {
        _saving = false;
        _changingProtection = false;
        changed();
      }
    }
    return true;
  }

  void _invalidateBalance() {
    _readingRevision++;
    _expiry?.cancel();
    _balance = null;
    _expiresAt = null;
  }

  /// 航财通的新读数只能撤销旧提醒，重新启用仍需门户在线确认。
  void observeRechargeBalance(int cents) {
    final current = settings;
    if (_disposed ||
        current == null ||
        current.thresholdCents == 0 ||
        current.promptsFor(cents)) {
      return;
    }
    _discardThrough = now();
    _invalidateBalance();
    _refresh = null;
    changed();
  }

  void _overviewChanged() {
    if (observeMetrics(_overview!.value.metrics)) changed();
  }

  /// “我的”刷新时以最新一组指标为准，不能让较早的首页查询覆盖它。
  bool observeMetrics(CampusSection<CampusMetrics> section) {
    if (_portal == null || service == null) return false;
    final invalid = section.loading || section.error != null || _stale;
    final observed = (section.data, invalid);
    if (_observed == observed) return false;
    _observed = observed;
    final previous = _balance;
    _applyMetrics(invalid ? null : section.data);
    return previous != null || _balance != null;
  }

  void _applyMetrics(CampusMetrics? metrics) {
    _invalidateBalance();
    final reading = metrics?.cardBalance;
    if (reading == null || _stale) return;
    final at = reading.fetchedAt;
    final current = now();
    if (at.isAfter(current) ||
        (_latestMetricAt != null && at.isBefore(_latestMetricAt!))) {
      return;
    }
    _latestMetricAt = at;
    // 只接受本次在线查询的北京余额。付款前发起的查询即使迟到也不能重新启用按钮。
    if (!canPay ||
        settings == null ||
        metrics?.onlineCardCampus != CampusArea.beijing ||
        reading is! CampusMetricValue<CampusAmount> ||
        (_discardThrough != null && !at.isAfter(_discardThrough!))) {
      return;
    }
    final value = reading.value;
    if (value.unit.isNotEmpty && value.unit != '元') return;
    final balance = campusCardCents(value.value);
    final expires = at.add(CoreSlotId.campusMetrics.staleTime);
    if (!settings!.promptsFor(balance) || !expires.isAfter(current)) return;
    _balance = balance;
    _expiresAt = expires;
    _expiry = Timer(expires.difference(current), () {
      _invalidateBalance();
      changed();
    });
  }

  bool get _freshBalance => _expiresAt?.isAfter(now()) == true && !_stale;

  Future<void> refresh() {
    final portal = _portal;
    if (service == null ||
        portal == null ||
        settings == null ||
        settings!.thresholdCents == 0 ||
        !canPay) {
      return Future.value();
    }
    if (_refresh case final pending?) return pending;
    final hadBalance = _balance != null;
    _invalidateBalance();
    if (hadBalance) changed();
    late final Future<void> pending;
    pending = _loadMetrics(portal, _readingRevision).whenComplete(() {
      if (identical(_refresh, pending)) _refresh = null;
    });
    return _refresh = pending;
  }

  Future<void> _loadMetrics(CampusAccountService portal, int revision) async {
    final CampusMetrics metrics;
    try {
      metrics = await portal.metrics();
    } on Object {
      // 门户错误已由资源槽位记录，不用上一次余额触发付款。
      return;
    }
    if (_disposed || revision != _readingRevision) return;
    _applyMetrics(metrics);
    changed();
  }

  void _reviewFailure(Object error, String text) {
    issue = error is UiError ? error : null;
    needsReview = true;
    message = text;
  }

  Future<void> recharge(int cents, String wallet, {bool quick = false}) async {
    final service = this.service;
    if (_disposed || service == null || !canPay) return;
    if (quick &&
        (!_freshBalance ||
            settings?.wallet != wallet ||
            settings?.rechargeCents != cents ||
            settings?.promptsFor(_balance) != true)) {
      return;
    }
    final account = _accountRevision;
    final revision = generation.value;
    final expires = _expiresAt;
    final verify = _verify;
    final requireVerification =
        verify != null &&
        (settings?.requiresVerification(quick: quick) ?? false);
    paying = true;
    _verifying = requireVerification;
    message = null;
    issue = null;
    _invalidateBalance();
    _refresh = null;
    final reading = _readingRevision;
    bool valid() =>
        _current(revision) &&
        (!quick ||
            (reading == _readingRevision &&
                expires?.isAfter(now()) == true &&
                !_stale));
    changed();
    try {
      if (requireVerification) {
        try {
          final verified = await verify(CampusCardVerification.recharge);
          if (!_sameAccount(account)) return;
          if (!verified) {
            message = '已取消验证，未发起充值。';
            return;
          }
        } on Object catch (error) {
          if (!_sameAccount(account)) return;
          issue = error is UiError ? error : null;
          message = issue?.message ?? '未通过生物验证，未发起充值。';
          return;
        }
        if (!valid()) {
          message = '充值条件已变化，本次未发起付款。';
          return;
        }
        _verifying = false;
        changed();
      }
      try {
        await saveReview(true);
      } on Object catch (error) {
        if (_sameAccount(account)) {
          _reviewFailure(error, '无法确认上次充值状态，本次未发起付款。请先核对航财通交费记录。');
        }
        return;
      }
      if (!_sameAccount(account)) return;
      // 本机写入期间也可能断网、切换校区，或收到较新的门户余额。
      if (!valid()) {
        message = '充值条件已变化，本次未发起付款。';
      } else {
        await _submit(service, account, cents, wallet);
      }
      if (!_sameAccount(account) || needsReview) return;
      try {
        await saveReview(false);
      } on Object catch (error) {
        if (_sameAccount(account)) {
          _reviewFailure(error, '${message!} 未能清除核对标记，请先核对交费记录。');
        }
      }
    } finally {
      if (_sameAccount(account)) {
        final aborted = _verifying;
        _verifying = false;
        paying = false;
        changed();
        if (aborted && _current(revision)) unawaited(refresh());
      }
    }
  }

  Future<void> _submit(
    CampusCardService service,
    int account,
    int cents,
    String wallet,
  ) async {
    try {
      final result = await service.recharge(cents, wallet);
      if (!_sameAccount(account)) return;
      needsReview = result == CampusCardPayment.syncing;
      message = switch (result) {
        CampusCardPayment.paid => '已支付 ¥${campusCardYuan(cents)}。',
        CampusCardPayment.syncing => '已支付 ¥${campusCardYuan(cents)}，等待校园卡同步。',
      };
    } on UiError catch (error) {
      if (!_sameAccount(account)) return;
      issue = error;
      if (error.code != UbaaErrorCode.outcomeUnknown) {
        message = error.message;
        return;
      }
      _reviewFailure(error, _unknown);
    } on Object catch (error) {
      if (!_sameAccount(account)) return;
      _reviewFailure(error, _unknown);
    }
    _discardThrough = now();
    // 阻止付款前已经发出的门户查询迟到后填回旧余额。
    metricsSlot()
      ?..markStale()
      ..cancelInFlight();
  }

  Future<void> confirmReview(BuildContext context) async {
    if (!needsReview || paying || clearing) return;
    final revision = generation.value;
    final reviewed = await uiConfirmIrreversible(
      context,
      title: '已核对交费记录？',
      message: '请先在航财通确认上一笔充值的状态，再决定是否继续充值。',
      action: '已核对',
      generation: generation,
    );
    if (!reviewed || !_current(revision) || !needsReview || clearing) return;
    final account = _accountRevision;
    clearing = true;
    changed();
    try {
      await saveReview(false);
      if (!_sameAccount(account)) return;
      needsReview = false;
      message = null;
      issue = null;
    } on Object catch (error) {
      if (_current(revision) && context.mounted) {
        UbaaFeedback.showError(context, '未能清除核对标记，请重试。', error);
      }
      return;
    } finally {
      if (_sameAccount(account)) {
        clearing = false;
        changed();
      }
    }
    await refresh();
  }

  Widget? reminder(VoidCallback open) {
    if (service == null) return null;
    final settings = this.settings;
    final quick =
        canPay &&
        _freshBalance &&
        message == null &&
        settings != null &&
        settings.promptsFor(_balance);
    if (!quick && message == null && !paying) return null;
    return _CardReminder(
      balance: quick ? _balance : null,
      detail: paying
          ? progress
          : message ?? campusCardWalletName(settings!.wallet!),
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
    final reading = _readingRevision;
    final cents = settings.rechargeCents;
    final amount = cents % 100 == 0 ? '${cents ~/ 100}' : campusCardYuan(cents);
    return Semantics(
      hint:
          '${supportsBiometrics && settings.requiresVerification(quick: true) ? '验证后' : '直接'}使用${campusCardWalletName(settings.wallet!)}支付',
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        onPressed: () {
          if (_current(revision) &&
              _freshBalance &&
              reading == _readingRevision &&
              identical(this.settings, settings) &&
              settings.promptsFor(_balance)) {
            unawaited(recharge(cents, settings.wallet!, quick: true));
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
