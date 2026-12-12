import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/store.dart';
import 'remote_key.dart';
import 'theme.dart';
import 'touchpad.dart';

/// The big control box (`.box`): the touchpad or the round D-pad, with the
/// switch between them in its top-right corner. The choice is remembered.
class ControlBox extends StatelessWidget {
  const ControlBox({super.key, required this.actions, required this.tint});

  final RemoteActions actions;
  final Color tint;

  void _send(String k, cmd) => actions.key(k, cmd: cmd);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: actions,
      builder: (context, _) {
        final pad = actions.padMode == PadMode.swipe;
        return Stack(
          children: [
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: pad
                    ? Touchpad(
                        key: const ValueKey('touchpad'),
                        send: _send,
                        tint: tint,
                      )
                    : DPad(key: const ValueKey('dpad-box'), send: _send),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: _ModeToggle(
                pad: pad,
                onChange: (p) {
                  Haptic.tick.play();
                  actions.setPadMode(p ? PadMode.swipe : PadMode.buttons);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The round D-pad (`.dpad`), as large as fits: 300 px at most, and 16 px
/// clear of the box on each axis. The arrows and OK grow with it, never
/// below their small-phone sizes.
class DPad extends StatelessWidget {
  const DPad({super.key, required this.send});
  final KeySender send;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final side = math.max(
          0.0,
          math.min(300.0, math.min(c.maxHeight - 16, c.maxWidth - 16)),
        );
        final arrowSize = math.max(26.0, side * .13);
        final okSize = math.max(15.0, side * .075);
        Widget arrow(String key, IconData icon, String label) => RemoteKey(
          key: ValueKey('dpad-$key'),
          keyName: key,
          send: send,
          haptic: Haptic.tick,
          look: KeyLook.bare,
          semanticLabel: label,
          child: Icon(icon, size: arrowSize),
        );
        return Center(
          child: Container(
            key: const ValueKey('dpad'),
            width: side,
            height: side,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                center: Alignment(0, -.4),
                colors: [Color(0xFF232228), Color(0xFF1A191E)],
              ),
              boxShadow: [
                BoxShadow(
                  color: Color(0x88000000),
                  blurRadius: 30,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: side * .3,
                  width: side * .4,
                  height: side * .3,
                  child: arrow('KEY_UP', Icons.keyboard_arrow_up_rounded, 'Up'),
                ),
                Positioned(
                  bottom: 0,
                  left: side * .3,
                  width: side * .4,
                  height: side * .3,
                  child: arrow(
                    'KEY_DOWN',
                    Icons.keyboard_arrow_down_rounded,
                    'Down',
                  ),
                ),
                Positioned(
                  left: 0,
                  top: side * .3,
                  width: side * .3,
                  height: side * .4,
                  child: arrow(
                    'KEY_LEFT',
                    Icons.keyboard_arrow_left_rounded,
                    'Left',
                  ),
                ),
                Positioned(
                  right: 0,
                  top: side * .3,
                  width: side * .3,
                  height: side * .4,
                  child: arrow(
                    'KEY_RIGHT',
                    Icons.keyboard_arrow_right_rounded,
                    'Right',
                  ),
                ),
                Positioned(
                  left: side * .3,
                  top: side * .3,
                  width: side * .4,
                  height: side * .4,
                  child: RemoteKey(
                    key: const ValueKey('dpad-KEY_ENTER'),
                    keyName: 'KEY_ENTER',
                    send: send,
                    look: KeyLook.solid,
                    radius: side * .2,
                    color: RemoteColors.key,
                    child: Text(
                      'OK',
                      style: TextStyle(
                        fontSize: okSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.pad, required this.onChange});
  final bool pad;
  final ValueChanged<bool> onChange;

  @override
  Widget build(BuildContext context) {
    Widget option(bool isPad, IconData icon, String label) {
      final on = pad == isPad;
      return Semantics(
        label: label,
        selected: on,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChange(isPad),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 34,
            height: 28,
            decoration: BoxDecoration(
              color: on ? const Color(0x18FFFFFF) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              icon,
              size: 17,
              color: on ? RemoteColors.ink : RemoteColors.dim,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0x40000000),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          option(true, Icons.touch_app_outlined, 'Touchpad'),
          option(false, Icons.gamepad_outlined, 'Buttons'),
        ],
      ),
    );
  }
}
