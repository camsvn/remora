import 'dart:async';

import 'package:flutter/material.dart';

import '../tv/protocol.dart';
import 'remote_key.dart';
import 'theme.dart';

/// The web remote's touchpad (`.pad`):
///
/// - A swipe of 28 px sends that arrow; the dominant direction decides.
/// - Keep going: one more step every 56 px along the same direction.
/// - Swipe and hold 420 ms: Press, so the TV keeps going; Release on lift.
/// - A tap is OK.
///
/// A tick for each step, a tap buzz for OK. Only the first finger counts.
class Touchpad extends StatefulWidget {
  const Touchpad({super.key, required this.send, required this.tint});

  final KeySender send;

  /// The open app's colour, tinting the pad and its effects.
  final Color tint;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

enum _Dir {
  right('KEY_RIGHT', Offset(1, 0)),
  left('KEY_LEFT', Offset(-1, 0)),
  up('KEY_UP', Offset(0, -1)),
  down('KEY_DOWN', Offset(0, 1));

  const _Dir(this.key, this.v);
  final String key;
  final Offset v;
}

class _TouchpadState extends State<Touchpad> with TickerProviderStateMixin {
  static const _swipe = 28.0;
  static const _step = 56.0;
  static const _hold = Duration(milliseconds: 420);

  int? _pointer;
  Offset _origin = Offset.zero;
  Offset _last = Offset.zero;
  bool _fired = false;
  bool _long = false;
  _Dir? _dir;
  String? _pressed;
  int _steps = 0;
  Timer? _holdT;
  Timer? _dotsT;

  bool _used = false;
  bool _touch = false;
  Offset _glowAt = Offset.zero;
  Offset _rippleAt = Offset.zero;
  _Dir? _edge;
  bool _dotsOn = false;

  late final _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final _chev = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  void _down(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _origin = e.localPosition;
    _fired = false;
    _long = false;
    _pressed = null;
    setState(() {
      _touch = true;
      _used = true;
      _glowAt = e.localPosition;
    });
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    setState(() => _glowAt = e.localPosition);
    final dir = _dir;
    if (_fired && dir != null) {
      final d = e.localPosition - _last;
      final along = d.dx * dir.v.dx + d.dy * dir.v.dy;
      if (along > _step && !_long) {
        _last = e.localPosition;
        _swipeTo(dir);
        _showDots(++_steps);
        _holdT?.cancel();
        _holdT = Timer(_hold, _startHold);
      }
      return;
    }
    final d = e.localPosition - _origin;
    if (d.distance > _swipe) {
      _fired = true;
      final next = d.dx.abs() > d.dy.abs()
          ? (d.dx > 0 ? _Dir.right : _Dir.left)
          : (d.dy > 0 ? _Dir.down : _Dir.up);
      _dir = next;
      _last = e.localPosition;
      _steps = 1;
      _swipeTo(next);
      _showDots(1);
      _holdT = Timer(_hold, _startHold);
    }
  }

  void _startHold() {
    final dir = _dir;
    if (_pointer == null || dir == null) return;
    _long = true;
    _pressed = dir.key;
    widget.send(dir.key, KeyCmd.press);
  }

  void _end(PointerEvent e, {required bool up}) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _holdT?.cancel();
    final pressed = _pressed;
    if (pressed != null) widget.send(pressed, KeyCmd.release);
    _pressed = null;
    if (up && !_fired) {
      widget.send('KEY_ENTER', KeyCmd.click);
      Haptic.tap.play();
      _rippleAt = e.localPosition;
      _ripple.forward(from: 0);
    }
    _dir = null;
    setState(() => _touch = false);
  }

  void _swipeTo(_Dir d) {
    widget.send(d.key, KeyCmd.click);
    Haptic.tick.play();
    setState(() => _edge = d);
    _chev.forward(from: 0);
    Future<void>.delayed(const Duration(milliseconds: 60), () {
      if (mounted && _edge == d) setState(() => _edge = null);
    });
  }

  void _showDots(int n) {
    _dotsT?.cancel();
    setState(() => _dotsOn = true);
    _dotsT = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _dotsOn = false);
    });
  }

  @override
  void dispose() {
    _holdT?.cancel();
    _dotsT?.cancel();
    final pressed = _pressed;
    if (pressed != null) widget.send(pressed, KeyCmd.release);
    _ripple.dispose();
    _chev.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tint = widget.tint;
    final top = Color.lerp(const Color(0xFF232228), tint, .22)!;
    final edgeColor = tint.withValues(alpha: .45);
    Widget edge(_Dir d, Alignment a, double? w, double? h) => Align(
      alignment: a,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _edge == d ? 1 : 0,
          duration: Duration(milliseconds: _edge == d ? 50 : 450),
          child: Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: a,
                end: -a,
                colors: [edgeColor, edgeColor.withValues(alpha: 0)],
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      label: 'Touchpad: swipe to move, tap for OK',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: (e) => _end(e, up: true),
        onPointerCancel: (e) => _end(e, up: false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 800),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 1.3,
              colors: [top, const Color(0xFF1A191E)],
              stops: const [0, .7],
            ),
            border: Border.all(color: const Color(0x08FFFFFF)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: Stack(
              children: [
                const Positioned.fill(child: CustomPaint(painter: _Grain())),
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _used ? 0 : 1,
                      duration: const Duration(milliseconds: 500),
                      child: const Center(
                        child: Text(
                          'Swipe to move\nTap for OK\nLonger swipe, more steps\n'
                          'Swipe and hold: the TV keeps going',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: RemoteColors.dim,
                            fontSize: 13,
                            height: 1.65,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: _glowAt.dx - 75,
                  top: _glowAt.dy - 75,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _touch ? .35 : 0,
                      duration: Duration(milliseconds: _touch ? 80 : 300),
                      child: Container(
                        width: 150,
                        height: 150,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              Color.lerp(tint, Colors.white, .45)!,
                              Colors.transparent,
                            ],
                            stops: const [0, .65],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                edge(_Dir.right, Alignment.centerRight, 60, double.infinity),
                edge(_Dir.left, Alignment.centerLeft, 60, double.infinity),
                edge(_Dir.up, Alignment.topCenter, double.infinity, 60),
                edge(_Dir.down, Alignment.bottomCenter, double.infinity, 60),
                Positioned(
                  left: _rippleAt.dx - 45,
                  top: _rippleAt.dy - 45,
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _ripple,
                      builder: (_, _) {
                        final t = Curves.easeOut.transform(_ripple.value);
                        return Opacity(
                          opacity: _ripple.isAnimating ? .7 * (1 - t) : 0,
                          child: Transform.scale(
                            scale: .3 + t,
                            child: Container(
                              width: 90,
                              height: 90,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: RemoteColors.ink,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Center(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _chev,
                      builder: (_, _) {
                        final d = _dir ?? _Dir.right;
                        final t = Curves.easeOut.transform(_chev.value);
                        final shift = -14 + 48 * t;
                        final o = _chev.isAnimating
                            ? (t < .35 ? t / .35 * .95 : .95 * (1 - t) / .65)
                            : 0.0;
                        return Opacity(
                          opacity: o.clamp(0, 1),
                          child: Transform.translate(
                            offset: d.v * shift,
                            child: RotatedBox(
                              quarterTurns: switch (d) {
                                _Dir.right => 0,
                                _Dir.down => 1,
                                _Dir.left => 2,
                                _Dir.up => 3,
                              },
                              child: const Icon(
                                Icons.chevron_right_rounded,
                                size: 46,
                                color: RemoteColors.ink,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _dotsOn ? 1 : 0,
                      duration: Duration(milliseconds: _dotsOn ? 0 : 300),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < _steps.clamp(0, 9); i++)
                            Container(
                              width: 6,
                              height: 6,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 2.5,
                              ),
                              decoration: const BoxDecoration(
                                color: RemoteColors.ink,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The pad's faint dot grain (`.grain`): a dot every 14 px.
class _Grain extends CustomPainter {
  const _Grain();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0x09FFFFFF);
    for (var y = 7.0; y < size.height; y += 14) {
      for (var x = 7.0; x < size.width; x += 14) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(_Grain old) => false;
}
