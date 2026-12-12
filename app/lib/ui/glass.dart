import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The web remote's liquid glass (`.row3 button`, `.vol`, `.dock`): a
/// translucent gradient with a sheen in the top-left, a bright rim and a soft
/// shadow. No backdrop blur here: only the sheets blur what's behind them.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 18,
    this.pressed = false,
    this.shadow = true,
  });

  final Widget child;
  final double radius;
  final bool pressed;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 80),
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: pressed
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x33FFFFFF), Color(0x14FFFFFF)],
              )
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x1FFFFFFF),
                  Color(0x08FFFFFF),
                  Color(0x10FFFFFF),
                ],
                stops: [0, .55, 1],
              ),
        boxShadow: shadow
            ? const [
                BoxShadow(
                  color: Color(0x73000000),
                  blurRadius: 28,
                  offset: Offset(0, 10),
                ),
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: CustomPaint(
        foregroundPainter: _GlassPainter(radius),
        child: ClipRRect(borderRadius: r, child: child),
      ),
    );
  }
}

/// Sheen, rim and the bright top edge of the glass.
class _GlassPainter extends CustomPainter {
  const _GlassPainter(this.radius);
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.save();
    canvas.clipRRect(rr);
    // sheen: radial-gradient(120% 90% at 25% -30%, #ffffff30, transparent 55%)
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(size.width * .25, -size.height * .3),
          size.width * .7,
          const [Color(0x30FFFFFF), Color(0x00FFFFFF)],
        ),
    );
    // inset 0 1px .5px #ffffff73: a bright line along the top edge
    canvas.drawRRect(
      rr.shift(const Offset(0, 1)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(
          rect.topCenter,
          rect.topCenter + const Offset(0, 6),
          const [Color(0x50FFFFFF), Color(0x00FFFFFF)],
        ),
    );
    canvas.restore();
    // rim: linear-gradient(155deg, #ffffff80, #ffffff10 35%, #ffffff05 60%, #ffffff40)
    canvas.drawRRect(
      rr.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          const [
            Color(0x80FFFFFF),
            Color(0x10FFFFFF),
            Color(0x05FFFFFF),
            Color(0x40FFFFFF),
          ],
          const [0, .35, .6, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) => old.radius != radius;
}

/// A sheet of frosted glass floating over the dimmed remote (`.sheet`).
class FrostedSheet extends StatelessWidget {
  const FrostedSheet({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(30);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 40,
            offset: Offset(0, -10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x992A2830), Color(0xCC16151A)],
              ),
              border: const Border(
                top: BorderSide(color: Color(0x66FFFFFF), width: .5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// The small handle at the top of a sheet.
class SheetGrab extends StatelessWidget {
  const SheetGrab({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    height: 4,
    margin: const EdgeInsets.fromLTRB(0, 8, 0, 16),
    decoration: BoxDecoration(
      color: const Color(0x30FFFFFF),
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

/// The open app's colour pooling behind the lower controls (`.amb`), at 42%,
/// hidden when the TV isn't on.
class AmbientGlow extends StatelessWidget {
  const AmbientGlow({super.key, required this.color, required this.visible});
  final Color color;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final a = Color.lerp(color, Colors.transparent, .45)!;
    final b = Color.lerp(
      Color.lerp(color, const Color(0xFF6A5CFF), .35)!,
      Colors.transparent,
      .55,
    )!;
    return IgnorePointer(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 400),
        opacity: visible ? .42 : 0,
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-.4, .1),
                    radius: .6,
                    colors: [a, a.withValues(alpha: 0)],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(.6, .6),
                    radius: .5,
                    colors: [b, b.withValues(alpha: 0)],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
