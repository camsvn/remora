import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tv/protocol.dart';
import 'glass.dart';
import 'theme.dart';

/// Sends one key to the TV as a Click, Press or Release.
typedef KeySender = void Function(String key, KeyCmd cmd);

/// How strongly a press buzzes; once per press, never per repeat.
enum Haptic {
  tick,
  tap,
  heavy;

  void play() => switch (this) {
    Haptic.tick => HapticFeedback.selectionClick(),
    Haptic.tap => HapticFeedback.lightImpact(),
    Haptic.heavy => HapticFeedback.heavyImpact(),
  };
}

/// How a key is drawn.
enum KeyLook {
  /// Liquid glass (Back/Home/Play, More's keys).
  glass,

  /// Transparent; lights up while held (volume −/+ inside the volume bar).
  flat,

  /// No background at all; only the icon brightens (D-pad arrows).
  bare,

  /// A solid fill in [RemoteKey.color] (colour keys, OK, keypad digits).
  solid,
}

/// The pseudo key for the Play/pause button: a tap toggles between
/// `KEY_PLAY` and `KEY_PAUSE`, starting with Play.
const playPause = 'PLAYPAUSE';

/// A remote button with the web remote's press rule:
///
/// - The press counts after the finger rests 100 ms, or on release if that
///   comes first. Moving more than 10 px before that cancels it (a slide off).
/// - A quick tap sends one Click.
/// - A hold sends Press, then Release when the finger lifts or slides off, so
///   the TV runs its own repeat.
/// - [playPause] toggles on each tap; a hold of 600 ms or more sends the same
///   key as last time.
/// - One haptic per press. Only the first finger counts.
class RemoteKey extends StatefulWidget {
  const RemoteKey({
    super.key,
    required this.keyName,
    required this.send,
    required this.child,
    this.haptic = Haptic.tap,
    this.look = KeyLook.glass,
    this.radius = 18,
    this.color,
    this.semanticLabel,
  });

  final String keyName;
  final KeySender send;
  final Widget child;
  final Haptic haptic;
  final KeyLook look;
  final double radius;
  final Color? color;
  final String? semanticLabel;

  @override
  State<RemoteKey> createState() => _RemoteKeyState();
}

class _RemoteKeyState extends State<RemoteKey> {
  static const _rest = Duration(milliseconds: 100);
  static const _slop = 10.0;
  static const _holdForSame = Duration(milliseconds: 600);

  int? _pointer;
  Offset _origin = Offset.zero;
  Timer? _wait;
  Timer? _longTimer;
  bool _long = false;
  bool _fired = false;
  bool _pressed = false;
  bool _held = false;
  Timer? _unhold;

  /// The key the next Play/pause hold repeats; Pause so the first tap plays.
  String _lastPlay = 'KEY_PAUSE';

  void _down(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _origin = e.position;
    _long = false;
    _longTimer = Timer(_holdForSame, () => _long = true);
    _fired = false;
    _pressed = false;
    _wait = Timer(_rest, () => _fire(tapOnly: false));
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    if ((e.position - _origin).distance > _slop) _stop(send: false);
  }

  void _up(PointerUpEvent e) {
    if (e.pointer == _pointer) _stop(send: true);
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _stop(send: false);
  }

  void _fire({required bool tapOnly}) {
    _fired = true;
    _unhold?.cancel();
    setState(() => _held = true);
    widget.haptic.play();
    if (widget.keyName == playPause) return; // decided on release
    if (!tapOnly) {
      _pressed = true;
      widget.send(widget.keyName, KeyCmd.press);
      return;
    }
    widget.send(widget.keyName, KeyCmd.click);
  }

  void _stop({required bool send}) {
    if (_pointer == null) return;
    _pointer = null;
    _wait?.cancel();
    _longTimer?.cancel();
    // A quick tap: one key, never a hold.
    if (send && !_fired) _fire(tapOnly: true);
    if (widget.keyName == playPause && _fired && send) {
      final tap = _lastPlay == 'KEY_PLAY' ? 'KEY_PAUSE' : 'KEY_PLAY';
      final k = _long ? _lastPlay : tap;
      widget.send(k, KeyCmd.click);
      _lastPlay = k;
    }
    if (_pressed) {
      _pressed = false;
      widget.send(widget.keyName, KeyCmd.release);
    }
    _unhold = Timer(const Duration(milliseconds: 90), () {
      if (mounted) setState(() => _held = false);
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _longTimer?.cancel();
    _unhold?.cancel();
    if (_pressed) widget.send(widget.keyName, KeyCmd.release);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fg = switch (widget.look) {
      KeyLook.bare => _held ? RemoteColors.ink : RemoteColors.dim,
      _ => RemoteColors.ink,
    };
    final content = IconTheme.merge(
      data: IconThemeData(color: fg),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fg),
        child: Center(child: widget.child),
      ),
    );
    final r = BorderRadius.circular(widget.radius);
    final Widget face = switch (widget.look) {
      KeyLook.glass => GlassSurface(
        radius: widget.radius,
        pressed: _held,
        child: content,
      ),
      KeyLook.flat => AnimatedContainer(
        duration: const Duration(milliseconds: 80),
        decoration: BoxDecoration(
          borderRadius: r,
          color: _held ? const Color(0x14FFFFFF) : Colors.transparent,
        ),
        child: content,
      ),
      KeyLook.bare => content,
      KeyLook.solid => AnimatedContainer(
        duration: const Duration(milliseconds: 80),
        decoration: BoxDecoration(
          borderRadius: r,
          color: _held
              ? Color.lerp(widget.color ?? RemoteColors.key, Colors.white, .1)
              : widget.color ?? RemoteColors.key,
        ),
        child: content,
      ),
    };
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _cancel,
        child: AnimatedScale(
          scale: _held && widget.look != KeyLook.bare ? .93 : 1,
          duration: Duration(milliseconds: _held ? 80 : 350),
          curve: _held ? Curves.linear : const Cubic(.34, 1.56, .64, 1),
          child: face,
        ),
      ),
    );
  }
}
