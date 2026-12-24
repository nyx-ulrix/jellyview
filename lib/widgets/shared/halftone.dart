import 'package:flutter/material.dart';

/// A strip of print dots that grow towards the bottom edge. Static, cached in its own layer, and only for places
/// where nothing is read on top of it.
class Halftone extends StatelessWidget {
  final double height;
  const Halftone({this.height = 72, super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(double.infinity, height),
              painter: _HalftonePainter(Theme.of(context).colorScheme.primary),
            ),
          ),
        ),
      );
}

class _HalftonePainter extends CustomPainter {
  final Color color;
  const _HalftonePainter(this.color);

  static const pitch = 9.0;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    var odd = false;
    for (var y = pitch / 2; y < size.height; y += pitch) {
      final radius = pitch * 0.55 * y / size.height;
      for (var x = odd ? pitch / 2 : 0.0; x < size.width + pitch; x += pitch) {
        path.addOval(Rect.fromCircle(center: Offset(x, y), radius: radius));
      }
      odd = !odd;
    }
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_HalftonePainter old) => old.color != color;
}
