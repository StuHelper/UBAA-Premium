import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../common/error_card.dart' show uiErrorDetailsAction;

/// 金额保持两位小数，币种和小数使用较小的同基线字形。
class CampusCardAmount extends StatelessWidget {
  const CampusCardAmount(this.cents, {super.key, required this.size});

  final int cents;
  final double size;

  @override
  Widget build(BuildContext context) {
    final yuan = campusCardYuan(cents);
    final point = yuan.indexOf('.');
    final small = TextStyle(fontSize: size * .72);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '¥',
              style: small.copyWith(letterSpacing: size * .08),
            ),
            TextSpan(text: yuan.substring(0, point)),
            TextSpan(text: yuan.substring(point), style: small),
          ],
        ),
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
          fontSize: size,
          height: 1.14,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class CampusCardBalance extends StatelessWidget {
  const CampusCardBalance({
    super.key,
    required this.cents,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onSettings,
  });

  final int? cents;
  final bool loading;
  final UiError? error;
  final VoidCallback? onRefresh, onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.onPrimaryContainer;
    return Card(
      color: colors.primaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.lerp(
                colors.surfaceContainerLow,
                colors.primaryContainer,
                .56,
              )!,
              colors.primaryContainer,
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: CustomPaint(
          painter: error != null ? null : _FlightPath(accent),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 10, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(context, accent),
                const SizedBox(height: 4),
                if (cents case final value?)
                  CampusCardAmount(value, size: 38)
                else if (error case final issue?) ...[
                  Text(issue.message, style: theme.textTheme.bodyMedium),
                  if (uiErrorDetailsAction(context, issue) case final details?)
                    TextButton(onPressed: details, child: const Text('错误详情')),
                ] else
                  Text('—', style: theme.textTheme.headlineLarge),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Color accent) {
    final compact =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(345);
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  '航财通余额',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(color: accent),
                ),
              ),
              IconButton(
                tooltip: '刷新航财通余额',
                onPressed: onRefresh,
                color: accent,
                icon: loading
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
        ),
        if (compact)
          IconButton(
            tooltip: '支付设置',
            color: accent,
            icon: const Icon(Icons.settings_outlined),
            onPressed: onSettings,
          )
        else
          Tooltip(
            message: '支付设置',
            child: TextButton.icon(
              onPressed: onSettings,
              icon: const Icon(Icons.settings_outlined, size: 17),
              label: const Text('支付设置'),
            ),
          ),
      ],
    );
  }
}

/// 右下角的纸飞机与航迹只占用卡片的装饰层，不影响长金额排版或触控。
class _FlightPath extends CustomPainter {
  const _FlightPath(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = (size.width / 365).clamp(.65, 1.2);
    canvas.save();
    canvas.translate(size.width, size.height);
    canvas.scale(scale);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6
      ..color = color.withValues(alpha: .28);
    final trail = Path()
      ..moveTo(-194, 6)
      ..cubicTo(-155, -54, -90, -20, -128, -16)
      ..cubicTo(-151, -13, -127, -52, -74, -44);
    final line = trail.computeMetrics().first;
    for (var i = 0.0; i < line.length; i += 8) {
      canvas.drawPath(line.extractPath(i, i + 3), pen);
    }
    final wing = Paint()..color = color.withValues(alpha: .22);
    canvas.drawPath(
      Path()
        ..moveTo(-78, -56)
        ..lineTo(-21, -75)
        ..lineTo(-60, -42)
        ..close(),
      wing,
    );
    wing.color = color.withValues(alpha: .38);
    canvas.drawPath(
      Path()
        ..moveTo(-60, -42)
        ..lineTo(-21, -75)
        ..lineTo(-62, -27)
        ..close(),
      wing,
    );
    wing.color = color.withValues(alpha: .30);
    canvas.drawPath(
      Path()
        ..moveTo(-55, -41)
        ..lineTo(-21, -75)
        ..lineTo(-36, -19)
        ..close(),
      wing,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlightPath oldDelegate) => oldDelegate.color != color;
}
