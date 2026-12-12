import 'dart:async';

import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/remote_controller.dart';
import '../tv/protocol.dart';
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';

/// The Add app sheet (the web's `.addp` panel, as a frosted sheet so it can
/// sit on the phone keyboard), or its "Remove X?" form when [removing] is set.
class AppSheet extends StatefulWidget {
  const AppSheet({
    super.key,
    required this.actions,
    required this.onClose,
    this.removing,
  });

  final RemoteActions actions;
  final VoidCallback onClose;
  final RowApp? removing;

  @override
  State<AppSheet> createState() => _AppSheetState();
}

class _AppSheetState extends State<AppSheet> {
  static const hint = 'Paste an app ID. The TV checks it before adding.';
  final _id = TextEditingController();
  String? _result;
  bool _error = false;
  bool _busy = false;
  Timer? _closeLater;

  @override
  void dispose() {
    _id.dispose();
    _closeLater?.cancel();
    super.dispose();
  }

  void _show(String text, {bool error = false}) => setState(() {
    _result = text;
    _error = error;
  });

  Future<void> _add() async {
    final id = _id.text.trim();
    if (_busy || id.isEmpty) return;
    Haptic.heavy.play();
    _busy = true;
    _show('Checking with the TV…');
    try {
      final app = await widget.actions.addApp(id);
      if (!mounted) return;
      _show('Added ${app.name}');
      _closeLater = Timer(const Duration(milliseconds: 1200), widget.onClose);
    } on AppError catch (e) {
      if (mounted) _show(e.message, error: true);
    } finally {
      _busy = false;
    }
  }

  Future<void> _remove(RowApp app) async {
    if (_busy) return;
    Haptic.heavy.play();
    _busy = true;
    try {
      await widget.actions.removeApp(app.appId!);
      widget.onClose();
    } on AppError catch (e) {
      if (mounted) _show(e.message, error: true);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rm = widget.removing;
    final line = rm != null
        ? (_result ?? 'Remove ${rm.name} from the app row?')
        : (_result ?? hint);
    final lineColor = _result == null
        ? (rm != null ? RemoteColors.ink : RemoteColors.dim)
        : _error
        ? RemoteColors.power
        : (_result!.startsWith('Checking')
              ? RemoteColors.dim
              : RemoteColors.live);
    return FrostedSheet(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: SheetGrab()),
          Text(
            line,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, height: 1.4, color: lineColor),
          ),
          const SizedBox(height: 10),
          if (rm == null) ...[
            TextField(
              controller: _id,
              autofocus: true,
              maxLength: 64,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _add(),
              style: const TextStyle(fontSize: 16, color: RemoteColors.ink),
              decoration: recessedField('e.g. 3202306031311'),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: SheetButton(label: 'Cancel', onTap: widget.onClose),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SheetButton(
                  label: rm == null ? 'Check and add' : 'Remove',
                  primary: true,
                  onTap: rm == null ? _add : () => _remove(rm),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The sunken text field of the sheets.
InputDecoration recessedField(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: const TextStyle(color: RemoteColors.dim),
  counterText: '',
  filled: true,
  fillColor: const Color(0x4D000000),
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: Color(0x1FFFFFFF)),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: RemoteColors.ink, width: 1.5),
  ),
);

/// A 46 px sheet button: glass, or ink-filled when [primary].
class SheetButton extends StatelessWidget {
  const SheetButton({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: primary ? RemoteColors.night : RemoteColors.ink,
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 46,
        child: primary
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: RemoteColors.ink,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(child: text),
              )
            : GlassSurface(
                radius: 16,
                shadow: false,
                child: Center(child: text),
              ),
      ),
    );
  }
}
