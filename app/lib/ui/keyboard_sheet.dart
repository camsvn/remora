import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/remote_actions.dart';
import 'app_sheet.dart' show recessedField;
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';

/// The keyboard sheet (`.sheet.kb`): each change replaces the text on the TV;
/// Enter ends input and presses Enter there, so a search runs. Opened by the
/// TV's own keyboard ([auto]), it says so and waits for a tap before
/// bringing up the phone keyboard.
class KeyboardSheet extends StatefulWidget {
  const KeyboardSheet({
    super.key,
    required this.actions,
    required this.auto,
    required this.onClose,
    this.onTyped,
  });

  final RemoteActions actions;
  final bool auto;
  final VoidCallback onClose;

  /// Called on the first change, so the screen knows not to close the sheet
  /// when the TV closes its keyboard.
  final VoidCallback? onTyped;

  @override
  State<KeyboardSheet> createState() => _KeyboardSheetState();
}

class _KeyboardSheetState extends State<KeyboardSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _typed = false;
  bool _waiting = true;

  @override
  void initState() {
    super.initState();
    _waiting = widget.auto;
    _focus.addListener(() {
      if (_focus.hasFocus && _waiting) setState(() => _waiting = false);
    });
    if (!widget.auto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    // Closed any way at all: tell the TV the typing is over.
    if (_typed) widget.actions.textEnd();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String v) {
    if (!_typed) widget.onTyped?.call();
    _typed = true;
    widget.actions.typeText(v);
    HapticFeedback.selectionClick();
  }

  Future<void> _search() async {
    Haptic.tap.play();
    _typed = false;
    _text.clear();
    widget.onClose();
    await widget.actions.textEnd();
    await widget.actions.key('KEY_ENTER');
  }

  @override
  Widget build(BuildContext context) {
    return FrostedSheet(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 200) widget.onClose();
            },
            child: const Center(child: SheetGrab()),
          ),
          if (widget.auto)
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                'The TV opened its keyboard, so this opened too',
                style: TextStyle(fontSize: 13, color: RemoteColors.ink),
              ),
            ),
          Row(
            children: [
              Semantics(
                button: true,
                label: 'Close keyboard',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptic.tick.play();
                    widget.onClose();
                  },
                  child: const SizedBox(
                    width: 44,
                    height: 46,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: RemoteColors.dim,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  maxLength: 500,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  onChanged: _changed,
                  onSubmitted: (_) => _search(),
                  style: const TextStyle(fontSize: 16, color: RemoteColors.ink),
                  decoration: recessedField(
                    _waiting ? 'Tap to type' : 'Type on the TV',
                  ),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              "Typing shows up in the TV's own search and sign-in boxes. "
              "YouTube and Netflix use their own keyboards, which don't "
              'accept it.',
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: RemoteColors.dim,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
