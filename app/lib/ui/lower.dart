import 'dart:async';

import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../tv/protocol.dart';
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';

/// Everything under the control box: Back, Home and Play stay put; below them
/// sits the volume bar, or the More panel while More is open.
class LowerArea extends StatelessWidget {
  const LowerArea({
    super.key,
    required this.actions,
    required this.more,
    this.compact = false,
  });

  final RemoteActions actions;
  final bool more;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final gap = compact ? 8.0 : 10.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MainRow(
          key: const ValueKey('row3'),
          actions: actions,
          height: compact ? 50 : 56,
        ),
        SizedBox(height: gap),
        AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            key: const ValueKey('lower-panel'),
            duration: const Duration(milliseconds: 220),
            child: more
                ? MorePanel(key: const ValueKey('more'), actions: actions)
                : VolumeBar(
                    key: const ValueKey('vol'),
                    actions: actions,
                    height: compact ? 50 : 56,
                  ),
          ),
        ),
      ],
    );
  }
}

void _send(RemoteActions a, String k, KeyCmd c) => a.key(k, cmd: c);

class _MainRow extends StatelessWidget {
  const _MainRow({super.key, required this.actions, required this.height});
  final RemoteActions actions;
  final double height;

  @override
  Widget build(BuildContext context) {
    void send(String k, KeyCmd c) => _send(actions, k, c);
    Widget key(String k, IconData icon, String label) => Expanded(
      child: SizedBox(
        height: height,
        child: RemoteKey(
          keyName: k,
          send: send,
          semanticLabel: label,
          child: Icon(icon, size: 24),
        ),
      ),
    );
    return Row(
      children: [
        key('KEY_RETURN', Icons.undo_rounded, 'Back'),
        const SizedBox(width: 10),
        key('KEY_HOME', Icons.home_outlined, 'Home'),
        const SizedBox(width: 10),
        key(playPause, Icons.play_arrow_rounded, 'Play or pause'),
      ],
    );
  }
}

/// The volume bar (`.vol`): − and + at the ends; the middle shows the TV's
/// level as a fill. Tap the middle to mute; drag across it to set the level
/// (the full width is 40 steps), sent at most every 150 ms.
class VolumeBar extends StatefulWidget {
  const VolumeBar({super.key, required this.actions, this.height = 56});
  final RemoteActions actions;
  final double height;

  @override
  State<VolumeBar> createState() => _VolumeBarState();
}

class _VolumeBarState extends State<VolumeBar> {
  static const _slop = 6.0;

  /// The level being dragged to; shown instead of the TV's until 1.5 s after
  /// the last change, so a slow poll can't make the bar jump back.
  int? _level;
  Timer? _hold;
  Timer? _throttle;
  bool _pending = false;

  int? _pointer;
  Offset _start = Offset.zero;
  int? _from;
  bool _moved = false;
  bool _drag = false;
  bool _down = false;

  int? get _shown => _level ?? widget.actions.view.volume;

  void _press(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _start = e.position;
    _from = _shown;
    _moved = false;
    _drag = false;
    setState(() => _down = true);
  }

  void _move(PointerMoveEvent e, double width) {
    if (e.pointer != _pointer) return;
    final d = e.position - _start;
    if (d.distance > _slop && !_moved) {
      _moved = true;
      setState(() => _down = false);
    }
    final from = _from;
    if (d.dx.abs() > _slop && from != null) _drag = true;
    if (!_drag || from == null) return;
    final next = (from + d.dx / width * 40).round().clamp(0, 100);
    if (next == _shown) return;
    Haptic.tick.play();
    setState(() => _level = next);
    _hold?.cancel();
    _hold = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _level = null);
    });
    _sendLevel();
  }

  void _sendLevel() {
    if (_throttle != null) {
      _pending = true;
      return;
    }
    final l = _level;
    if (l != null) widget.actions.setVolume(l);
    _throttle = Timer(const Duration(milliseconds: 150), () {
      _throttle = null;
      if (_pending) {
        _pending = false;
        _sendLevel();
      }
    });
  }

  void _up(PointerEvent e, {required bool tap}) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    setState(() => _down = false);
    if (tap && !_moved) {
      Haptic.tap.play();
      widget.actions.key('KEY_MUTE');
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    _throttle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.actions;
    void send(String k, KeyCmd c) => _send(a, k, c);
    Widget end(String k, IconData icon, String label) => SizedBox(
      width: 64,
      child: RemoteKey(
        keyName: k,
        send: send,
        haptic: Haptic.tick,
        look: KeyLook.bare,
        semanticLabel: label,
        child: Icon(icon, size: 22),
      ),
    );
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        final muted = a.view.muted == true;
        final level = _shown;
        final label = muted ? 'Muted' : (level == null ? 'Volume' : '$level');
        return SizedBox(
          height: widget.height,
          child: GlassSurface(
            radius: widget.height / 2,
            child: Row(
              children: [
                end('KEY_VOLDOWN', Icons.remove_rounded, 'Volume down'),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) => Semantics(
                      slider: true,
                      label: 'Volume. Tap to mute',
                      value: level?.toString(),
                      child: Listener(
                        key: const ValueKey('vol-mid'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _press,
                        onPointerMove: (e) => _move(e, c.maxWidth),
                        onPointerUp: (e) => _up(e, tap: true),
                        onPointerCancel: (e) => _up(e, tap: false),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 120),
                          opacity: _down ? .6 : 1,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (level != null) ...[
                                Positioned(
                                  left: 12,
                                  right: 12,
                                  bottom: 9,
                                  height: 3,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: const Color(0x14FFFFFF),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: 12,
                                  bottom: 9,
                                  height: 3,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    width: (c.maxWidth - 24) * level / 100,
                                    decoration: BoxDecoration(
                                      color:
                                          (muted
                                                  ? RemoteColors.power
                                                  : RemoteColors.ink)
                                              .withValues(alpha: .55),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                              ],
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    muted
                                        ? Icons.volume_off_rounded
                                        : Icons.volume_up_rounded,
                                    size: 18,
                                    color: muted
                                        ? RemoteColors.power
                                        : RemoteColors.dim,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: level == null && !muted
                                          ? FontWeight.w400
                                          : FontWeight.w600,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: muted
                                          ? RemoteColors.power
                                          : level == null
                                          ? RemoteColors.dim
                                          : RemoteColors.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                end('KEY_VOLUP', Icons.add_rounded, 'Volume up'),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The More panel (`.lp[data-p=more]`): menus, channels and seeking, and the
/// four colour keys.
class MorePanel extends StatelessWidget {
  const MorePanel({super.key, required this.actions});
  final RemoteActions actions;

  @override
  Widget build(BuildContext context) {
    void send(String k, KeyCmd c) => _send(actions, k, c);
    Widget tile(String k, IconData icon, String text, {String? label}) =>
        Expanded(
          child: SizedBox(
            height: 58,
            child: RemoteKey(
              keyName: k,
              send: send,
              radius: 16,
              semanticLabel: label ?? text,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20),
                  const SizedBox(height: 4),
                  Text(
                    text,
                    style: const TextStyle(
                      fontSize: 11,
                      color: RemoteColors.dim,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    Widget colour(String k, Color c, String label) => Expanded(
      child: SizedBox(
        height: 26,
        child: RemoteKey(
          keyName: k,
          send: send,
          look: KeyLook.solid,
          color: c,
          radius: 13,
          haptic: Haptic.tick,
          semanticLabel: label,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    const gap = SizedBox(width: 8);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            tile('KEY_SOURCE', Icons.input_rounded, 'Source'),
            gap,
            tile('KEY_MENU', Icons.settings_outlined, 'Settings'),
            gap,
            tile('KEY_INFO', Icons.info_outline_rounded, 'Info'),
            gap,
            tile('KEY_GUIDE', Icons.view_list_outlined, 'Guide'),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            tile(
              'KEY_CHUP',
              Icons.keyboard_arrow_up_rounded,
              'CH',
              label: 'Channel up',
            ),
            gap,
            tile(
              'KEY_CHDOWN',
              Icons.keyboard_arrow_down_rounded,
              'CH',
              label: 'Channel down',
            ),
            gap,
            tile('KEY_REWIND', Icons.fast_rewind_rounded, 'Rewind'),
            gap,
            tile(
              'KEY_FF',
              Icons.fast_forward_rounded,
              'Forward',
              label: 'Fast forward',
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            colour('KEY_RED', const Color(0xFFE0524B), 'Red'),
            gap,
            colour('KEY_GREEN', const Color(0xFF46A865), 'Green'),
            gap,
            colour('KEY_YELLOW', const Color(0xFFE0BD4B), 'Yellow'),
            gap,
            colour('KEY_CYAN', const Color(0xFF4B86E0), 'Blue'),
          ],
        ),
      ],
    );
  }
}
