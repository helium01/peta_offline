import 'package:flutter/material.dart';

/// Diagram ilustrasi bergaya 3D isometrik untuk setiap langkah Tips & Trik / Survival.
class Step3dDiagram extends StatelessWidget {
  const Step3dDiagram({
    super.key,
    required this.visualId,
    required this.accentColor,
  });

  final String visualId;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 92,
      height: 68,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accentColor.withOpacity(0.10),
            accentColor.withOpacity(0.24),
          ],
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accentColor.withOpacity(0.25)),
      ),
      child: CustomPaint(
        painter: _IsometricStepPainter(
          visualId: visualId,
          accentColor: accentColor,
        ),
      ),
    );
  }
}

class _IsometricStepPainter extends CustomPainter {
  const _IsometricStepPainter({
    required this.visualId,
    required this.accentColor,
  });

  final String visualId;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Ground shadow
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.84),
        width: w * 0.72,
        height: h * 0.16,
      ),
      Paint()..color = accentColor.withOpacity(0.18),
    );

    if (visualId.startsWith('tent-')) {
      _paintTentStep(canvas, w, h, visualId);
    } else if (visualId == 'pack-1') {
      _paintPack(canvas, w, h);
    } else if (visualId == 'stove-1') {
      _paintStove(canvas, w, h);
    } else if (visualId == 'layer-1') {
      _paintLayer(canvas, w, h);
    } else if (visualId == 'knot-loop') {
      _paintKnotLoop(canvas, w, h);
    } else if (visualId == 'knot-hitch') {
      _paintKnotHitch(canvas, w, h);
    } else if (visualId == 'lash-square') {
      _paintLashSquare(canvas, w, h);
    } else if (visualId == 'lash-tripod') {
      _paintLashTripod(canvas, w, h);
    } else {
      _paintWarningTriangle(canvas, w, h);
    }
  }

  void _paintTentStep(Canvas canvas, double w, double h, String id) {
    // Groundsheet diamond
    final sheet = Path()
      ..moveTo(w * 0.18, h * 0.74)
      ..lineTo(w * 0.50, h * 0.58)
      ..lineTo(w * 0.82, h * 0.74)
      ..lineTo(w * 0.50, h * 0.88)
      ..close();
    canvas.drawPath(sheet, Paint()..color = Colors.blueGrey.shade400);

    if (id == 'tent-1') {
      final arrow = Paint()
        ..color = accentColor
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(w * 0.5, h * 0.25), Offset(w * 0.5, h * 0.52), arrow);
      canvas.drawLine(Offset(w * 0.42, h * 0.44), Offset(w * 0.5, h * 0.52), arrow);
      canvas.drawLine(Offset(w * 0.58, h * 0.44), Offset(w * 0.5, h * 0.52), arrow);
      return;
    }

    // Crossed X poles for tent-2 and tent-3
    final polePaint = Paint()
      ..color = const Color(0xFFF59E0B)
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke;
    final p1 = Path()
      ..moveTo(w * 0.22, h * 0.74)
      ..quadraticBezierTo(w * 0.50, h * 0.08, w * 0.78, h * 0.74);
    final p2 = Path()
      ..moveTo(w * 0.30, h * 0.66)
      ..quadraticBezierTo(w * 0.50, h * 0.12, w * 0.70, h * 0.82);

    if (id == 'tent-3' || id == 'tent-4' || id == 'tent-5') {
      final dome = Path()
        ..moveTo(w * 0.20, h * 0.74)
        ..quadraticBezierTo(w * 0.50, h * 0.10, w * 0.80, h * 0.74)
        ..lineTo(w * 0.50, h * 0.86)
        ..close();
      canvas.drawPath(
        dome,
        Paint()
          ..color = id == 'tent-3'
              ? const Color(0xFFA7F3D0)
              : const Color(0xFF047857),
      );
      // Door
      final door = Path()
        ..moveTo(w * 0.40, h * 0.81)
        ..quadraticBezierTo(w * 0.50, h * 0.45, w * 0.60, h * 0.81)
        ..close();
      canvas.drawPath(door, Paint()..color = const Color(0xFF1E293B));
    }

    if (id == 'tent-2' || id == 'tent-3') {
      canvas.drawPath(p1, polePaint);
      canvas.drawPath(p2, polePaint);
    }

    if (id == 'tent-5') {
      final guy = Paint()
        ..color = const Color(0xFFEA580C)
        ..strokeWidth = 2.0;
      canvas.drawLine(Offset(w * 0.28, h * 0.56), Offset(w * 0.12, h * 0.80), guy);
      canvas.drawLine(Offset(w * 0.72, h * 0.56), Offset(w * 0.88, h * 0.80), guy);
      final stake = Paint()
        ..color = Colors.blueGrey.shade700
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(w * 0.10, h * 0.72), Offset(w * 0.14, h * 0.84), stake);
      canvas.drawLine(Offset(w * 0.90, h * 0.72), Offset(w * 0.86, h * 0.84), stake);
    }
  }

  void _paintPack(Canvas canvas, double w, double h) {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.30, h * 0.16, w * 0.40, h * 0.68),
      const Radius.circular(10),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xFF0284C7));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.34, h * 0.22, w * 0.32, h * 0.15),
        const Radius.circular(5),
      ),
      Paint()..color = const Color(0xFF38BDF8),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.34, h * 0.41, w * 0.32, h * 0.20),
        const Radius.circular(5),
      ),
      Paint()..color = const Color(0xFF0369A1),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.34, h * 0.65, w * 0.32, h * 0.14),
        const Radius.circular(5),
      ),
      Paint()..color = const Color(0xFF7DD3FC),
    );
  }

  void _paintStove(Canvas canvas, double w, double h) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.28, h * 0.62, w * 0.44, h * 0.18),
        const Radius.circular(5),
      ),
      Paint()..color = Colors.blueGrey.shade600,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.36, h * 0.40, w * 0.28, h * 0.22),
        const Radius.circular(4),
      ),
      Paint()..color = Colors.blueGrey.shade300,
    );
    final flame = Path()
      ..moveTo(w * 0.45, h * 0.40)
      ..quadraticBezierTo(w * 0.50, h * 0.18, w * 0.55, h * 0.40)
      ..close();
    canvas.drawPath(flame, Paint()..color = const Color(0xFFF97316));
  }

  void _paintLayer(Canvas canvas, double w, double h) {
    for (var i = 0; i < 3; i++) {
      final inset = i * 6.0;
      final colors = [
        const Color(0xFF4F46E5),
        const Color(0xFF818CF8),
        const Color(0xFFE0E7FF),
      ];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            w * 0.28 + inset,
            h * 0.18 + inset * 0.6,
            w * 0.44 - inset * 2,
            h * 0.62 - inset * 1.2,
          ),
          const Radius.circular(8),
        ),
        Paint()..color = colors[i],
      );
    }
  }

  void _paintKnotLoop(Canvas canvas, double w, double h) {
    final rope = Paint()
      ..color = const Color(0xFFD97706)
      ..strokeWidth = 4.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(Offset(w * 0.50, h * 0.44), 14, rope);
    canvas.drawLine(Offset(w * 0.20, h * 0.72), Offset(w * 0.80, h * 0.72), rope);
  }

  void _paintKnotHitch(Canvas canvas, double w, double h) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.44, h * 0.14, w * 0.12, h * 0.72),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xFF78350F),
    );
    final rope = Paint()
      ..color = const Color(0xFFF59E0B)
      ..strokeWidth = 3.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.18, h * 0.42), Offset(w * 0.62, h * 0.42), rope);
    canvas.drawLine(Offset(w * 0.38, h * 0.60), Offset(w * 0.82, h * 0.60), rope);
  }

  void _paintLashSquare(Canvas canvas, double w, double h) {
    final wood = Paint()..color = const Color(0xFF78350F);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.45, h * 0.14, w * 0.10, h * 0.72),
        const Radius.circular(3),
      ),
      wood,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.18, h * 0.44, w * 0.64, h * 0.12),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF92400E),
    );
    final rope = Paint()
      ..color = const Color(0xFFF59E0B)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.42, h * 0.40), Offset(w * 0.58, h * 0.60), rope);
    canvas.drawLine(Offset(w * 0.58, h * 0.40), Offset(w * 0.42, h * 0.60), rope);
  }

  void _paintLashTripod(Canvas canvas, double w, double h) {
    final wood = Paint()
      ..color = const Color(0xFF78350F)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.50, h * 0.18), Offset(w * 0.24, h * 0.84), wood);
    canvas.drawLine(Offset(w * 0.50, h * 0.18), Offset(w * 0.76, h * 0.84), wood);
    canvas.drawLine(Offset(w * 0.50, h * 0.18), Offset(w * 0.50, h * 0.86), wood);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.40, h * 0.24, w * 0.20, h * 0.10),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xFFF59E0B),
    );
  }

  void _paintWarningTriangle(Canvas canvas, double w, double h) {
    final tri = Path()
      ..moveTo(w * 0.50, h * 0.16)
      ..lineTo(w * 0.78, h * 0.78)
      ..lineTo(w * 0.22, h * 0.78)
      ..close();
    canvas.drawPath(tri, Paint()..color = accentColor);
    canvas.drawCircle(
      Offset(w * 0.50, h * 0.54),
      10,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _IsometricStepPainter oldDelegate) =>
      oldDelegate.visualId != visualId ||
      oldDelegate.accentColor != accentColor;
}
