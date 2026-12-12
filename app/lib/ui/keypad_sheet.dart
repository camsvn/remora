import 'dart:async';

import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../tv/protocol.dart';
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';

/// The number pad sheet (`.sheet.nums`): digits, Prev and List, with the last
/// four digits shown for 2.5 s so you can see the channel you typed.
class KeypadSheet extends StatefulWidget {
  const KeypadSheet({super.key, required this.actions, required this.onClose});

  final RemoteActions actions;
  final VoidCallback onClose;

  @override
  State<KeypadSheet> createState() => _KeypadSheetState();
}

class _KeypadSheetState extends State<KeypadSheet> {
  String _shown = '';
  Timer? _clear;

  static const _keys = [
    ('1', 'KEY_1', '1'),
    ('2', 'KEY_2', '2'),
    ('3', 'KEY_3', '3'),
    ('4', 'KEY_4', '4'),
    ('5', 'KEY_5', '5'),
    ('6', 'KEY_6', '6'),
    ('7', 'KEY_7', '7'),
    ('8', 'KEY_8', '8'),
    ('9', 'KEY_9', '9'),
    ('Prev', 'KEY_PRECH', 'Previous channel'),
    ('0', 'KEY_0', '0'),
    ('List', 'KEY_CH_LIST', 'Channel list'),
  ];

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  void _send(String key, KeyCmd cmd) {
    widget.actions.key(key, cmd: cmd);
    final digit = key.substring(4);
    if (cmd != KeyCmd.release && RegExp(r'^\d$').hasMatch(digit)) {
      final s = _shown + digit;
      setState(() => _shown = s.length > 4 ? s.substring(s.length - 4) : s);
      _clear?.cancel();
      _clear = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _shown = '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FrostedSheet(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 200) widget.onClose();
            },
            child: const Center(child: SheetGrab()),
          ),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      _shown,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 4,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Close number pad',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptic.tick.play();
                    widget.onClose();
                  },
                  child: const SizedBox(
                    width: 44,
                    height: 40,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: RemoteColors.dim,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.1,
            children: [
              for (final (text, key, label) in _keys)
                RemoteKey(
                  keyName: key,
                  send: _send,
                  radius: 16,
                  semanticLabel: label,
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: text.length > 1 ? 14 : 22,
                      fontWeight: FontWeight.w500,
                      color: text.length > 1
                          ? RemoteColors.dim
                          : RemoteColors.ink,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
