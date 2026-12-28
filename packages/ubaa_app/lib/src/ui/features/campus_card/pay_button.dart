import 'dart:math' as math;

import 'package:flutter/material.dart';

class CampusCardPayButton extends StatelessWidget {
  const CampusCardPayButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton.filledTonal(
      tooltip: '校园卡付款码',
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(36),
        minimumSize: const Size.square(36),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: EdgeInsets.zero,
        backgroundColor: colors.primaryContainer,
        side: BorderSide(color: colors.primary.withValues(alpha: 0.2)),
      ),
      icon: CustomPaint(
        size: const Size.square(20),
        painter: _PayMark(colors.onPrimaryContainer),
      ),
    );
  }
}

/// 四角取景框和双横人民币符号。
class _PayMark extends CustomPainter {
  const _PayMark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 26);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final frame = Path()
      ..moveTo(7.5, 1.5)
      ..lineTo(6, 1.5)
      ..arcToPoint(
        const Offset(1.5, 6),
        radius: const Radius.circular(4.5),
        clockwise: false,
      )
      ..lineTo(1.5, 8);
    canvas.save();
    canvas.translate(13, 13);
    for (var i = 0; i < 4; i++) {
      canvas.drawPath(frame.shift(const Offset(-13, -13)), stroke);
      canvas.rotate(math.pi / 2);
    }
    canvas.restore();
    final yen = Path()
      ..moveTo(9.8, 7.4)
      ..lineTo(13, 12.1)
      ..lineTo(16.2, 7.4)
      ..moveTo(13, 12.1)
      ..lineTo(13, 19.5)
      ..moveTo(9.3, 12.1)
      ..lineTo(16.7, 12.1)
      ..moveTo(9.3, 15.9)
      ..lineTo(16.7, 15.9);
    canvas.drawPath(yen, stroke..strokeWidth = 2.2);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PayMark oldDelegate) => color != oldDelegate.color;
}
