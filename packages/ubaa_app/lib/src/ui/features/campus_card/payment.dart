import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:ubaa_app/domain.dart';

import '../../common/state_panel.dart';
import '../../shared/feedback.dart';
import '../../shared/loading.dart';
import '../../shared/text.dart';
import '../../theme.dart';
import 'home.dart';

class CampusCardPaymentPane extends StatefulWidget {
  const CampusCardPaymentPane({
    super.key,
    required this.card,
    required this.selected,
    required this.active,
  });

  final CampusCardHome card;
  final bool selected;
  final bool active;

  @override
  State<CampusCardPaymentPane> createState() => _CampusCardPaymentPaneState();
}

class _CampusCardPaymentPaneState extends State<CampusCardPaymentPane> {
  static const _interval = Duration(seconds: 15);
  static final _clock = DateFormat('HH:mm:ss');

  late final AppLifecycleListener _lifecycle;
  late final _generation = widget.card.generation.value;
  bool _foreground = switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };
  int _revision = 0;
  bool _loading = false;
  bool _checking = false;
  bool _verified = false;
  bool _denied = false;
  Timer? _timer;
  ui.Image? _image;
  CampusCardPayCode? _code;
  UiError? _error;

  bool get _visible =>
      mounted &&
      widget.selected &&
      widget.active &&
      _foreground &&
      _generation == widget.card.generation.value;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final resumed = state == AppLifecycleState.resumed;
        // Android 弹出系统验证框时会暂时失去焦点。实际退到后台仍撤销本次验证。
        if (!_foreground && state == AppLifecycleState.inactive) {
          return;
        }
        setState(() => _foreground = resumed);
        if (_checking && state == AppLifecycleState.inactive) return;
        _syncVisibility();
      },
    );
    _syncVisibility();
  }

  @override
  void didUpdateWidget(covariant CampusCardPaymentPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 主动离开页签后重新进入是一次新操作。仅打开错误详情不清除失败状态。
    if (!widget.selected) _error = null;
    if (widget.active != oldWidget.active ||
        widget.selected != oldWidget.selected) {
      _syncVisibility();
    }
  }

  void _syncVisibility() {
    if (!_visible) {
      _clear();
    } else if (_error == null && !_denied) {
      // 关闭错误详情或恢复前台时保留重试入口，不重放失败的取码请求。
      unawaited(_refresh());
    }
  }

  void _clear() {
    _revision++;
    _timer?.cancel();
    _image?.dispose();
    _image = null;
    _code = null;
    _verified = false;
    _denied = false;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _clear();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!_visible || _loading || !widget.card.settingsLoaded) return;
    final revision = _revision;
    bool current() => _visible && _revision == revision;
    _timer?.cancel();
    setState(() {
      _loading = true;
      _denied = false;
      _error = null;
      _image?.dispose();
      _image = null;
    });
    ui.Codec? codec;
    try {
      if (widget.card.settings?.verifyPayCode == true && !_verified) {
        _checking = true;
        try {
          final verified = await widget.card.verifyPayCode();
          if (!mounted || revision != _revision) return;
          _verified = verified;
          _denied = !verified;
        } on Object catch (error) {
          if (!mounted || revision != _revision) return;
          _denied = true;
          _error = error is UiError ? error : null;
        } finally {
          _checking = false;
        }
        if (!current() || !_verified) return;
      }
      final code = await widget.card.requestCode(current);
      if (!current() || code == null) return;
      widget.card.observeRechargeBalance(code.balanceCents);
      // 直接解码原图，避免 ImageProvider 把支付凭据存入全局图片缓存。
      codec = await ui.instantiateImageCodec(code.imagePng);
      if (!current()) return;
      final image = (await codec.getNextFrame()).image;
      if (!current()) {
        image.dispose();
        return;
      }
      _code = code;
      _image = image;
      _timer = Timer(_interval, _refresh);
    } on Object catch (error) {
      if (!current()) return;
      _code = null;
      _error = error is UiError
          ? error
          : const UiError(
              code: UbaaErrorCode.internalError,
              title: '暂时无法获取付款码',
              message: '请稍后重新获取。',
            );
    } finally {
      codec?.dispose();
      _loading = false;
      if (current()) {
        setState(() {});
      } else if (_visible) {
        // 离开后又回到了付款页，等上一次请求结束再取新码。
        unawaited(_refresh());
      }
    }
  }

  Future<void> _toggleBalance() async {
    final card = widget.card;
    if (!_visible || !card.settingsReady) return;
    final settings = card.settings ?? CampusCardSettings.defaults;
    try {
      await card.save(settings.copyWith(hideBalance: !settings.hideBalance));
    } on Object catch (error) {
      if (mounted && _visible) {
        UbaaFeedback.showError(context, '余额显示设置未保存', error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    if (_denied) {
      return SingleChildScrollView(
        child: UiStatePanel(
          icon: Icons.lock_outline,
          title: '付款码已锁定',
          detail: _error?.message ?? '通过生物验证后才能出示付款码。',
          error: _error,
          action: '重新验证',
          onAction: _refresh,
        ),
      );
    }
    final code = _code;
    if (code == null) {
      final error = _error;
      return error == null
          ? const Center(child: LoadingGlyph(dimension: 28))
          : SingleChildScrollView(
              child: UiStatePanel(
                icon: Icons.account_balance_wallet_outlined,
                title: error.title,
                detail: error.message,
                error: error,
                action: '重试',
                onAction: _refresh,
              ),
            );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final time = homeCampusTime(
      DateTime.fromMillisecondsSinceEpoch(code.fetchedAt),
    );
    return ListView(
      padding: UbaaTheme.pageInsets(context, top: 12, bottom: 32),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(code.name, style: theme.textTheme.titleLarge),
                        Text(code.studentId, style: secondary),
                      ],
                    ),
                    _balance(context, code.balanceCents),
                  ],
                ),
                const SizedBox(height: 20),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(
                            UbaaTheme.cardRadius,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: _image == null
                              ? const LoadingGlyph(dimension: 28)
                              : Semantics(
                                  image: true,
                                  label: '校园卡付款二维码',
                                  child: RawImage(
                                    image: _image,
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.none,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '付款码可用于消费，请勿截图或转发。',
                  style: secondary,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('取码时间 ${_clock.format(time)}', style: secondary),
                        Text(
                          '每 ${_interval.inSeconds} 秒自动刷新',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: _loading ? null : _refresh,
                      icon: const Icon(Icons.refresh_rounded, size: 19),
                      label: const Text('刷新付款码'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _balance(BuildContext context, int cents) {
    final card = widget.card;
    final theme = Theme.of(context);
    final hidden = !card.settingsReady || (card.settings?.hideBalance ?? false);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '校园卡余额',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                hidden ? '••••' : uiFormatYuanCents(cents),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: hidden ? '显示余额' : '隐藏余额',
          icon: Icon(
            hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          ),
          onPressed: card.settingsReady && !card.paying && !card.clearing
              ? _toggleBalance
              : null,
        ),
      ],
    );
  }
}
