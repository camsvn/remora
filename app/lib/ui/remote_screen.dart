import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/remote_controller.dart';
import '../tv/protocol.dart';
import 'app_rail.dart';
import 'app_sheet.dart';
import 'control_box.dart';
import 'copy.dart';
import 'dock.dart';
import 'glass.dart';
import 'header.dart';
import 'keyboard_sheet.dart';
import 'keypad_sheet.dart';
import 'lower.dart';
import 'remote_key.dart';
import 'state_card.dart';
import 'theme.dart';
import 'tv_picker.dart';
import 'volume_keys.dart';

/// The remote, laid out like the web remote in web/samsung_remote.py:
/// header, app row, control box, Back/Home/Play, volume (or More), and the
/// dock. The keyboard, keypad and Add app sheets slide up over it, on top of
/// the phone keyboard; a state card covers the controls while the TV can't
/// take keys.
class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key, required this.actions, this.onOpenSettings});

  final RemoteActions actions;
  final VoidCallback? onOpenSettings;

  /// At this logical height or less, the compact sizes are used.
  static const compactHeight = 640.0;

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  final _opening = Opening();
  DockTab? _tab;
  bool _auto = false;
  bool _kbTyped = false;
  bool _appSheet = false;
  RowApp? _removing;
  bool _ime = false;

  RemoteActions get _a => widget.actions;

  @override
  void initState() {
    super.initState();
    _ime = _a.view.ime;
    _a.addListener(_changed);
  }

  @override
  void didUpdateWidget(RemoteScreen old) {
    super.didUpdateWidget(old);
    if (old.actions != widget.actions) {
      old.actions.removeListener(_changed);
      widget.actions.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _a.removeListener(_changed);
    _opening.dispose();
    super.dispose();
  }

  /// The web's rules: a card closes every panel; the TV opening its keyboard
  /// opens ours; the TV closing it closes ours, unless someone typed.
  void _changed() {
    final v = _a.view;
    if (!mounted) return;
    if (CardCopy.of(v.state) != null && (_tab != null || _appSheet)) {
      setState(_closeAll);
    } else if (v.state == RemoteState.on &&
        v.ime &&
        !_ime &&
        _tab != DockTab.keyboard) {
      Haptic.tap.play();
      setState(() {
        _closeAll();
        _tab = DockTab.keyboard;
        _auto = true;
      });
    } else if (!v.ime && _auto && _tab == DockTab.keyboard && !_kbTyped) {
      setState(_closeAll);
    }
    _ime = v.ime;
  }

  void _closeAll() {
    _tab = null;
    _auto = false;
    _kbTyped = false;
    _appSheet = false;
    _removing = null;
  }

  void _close() => setState(_closeAll);

  void _dock(DockTab t) {
    Haptic.tick.play();
    setState(() {
      final same = _tab == t;
      _closeAll();
      if (!same) _tab = t;
    });
  }

  void _openAppSheet(RowApp? removing) => setState(() {
    _closeAll();
    _appSheet = true;
    _removing = removing;
  });

  Widget _dim(bool off, Widget child) => IgnorePointer(
    ignoring: off,
    child: AnimatedOpacity(
      duration: const Duration(milliseconds: 300),
      opacity: off ? .25 : 1,
      child: child,
    ),
  );

  Widget? _sheet() {
    if (_appSheet) {
      return AppSheet(
        key: ValueKey('app-${_removing?.appId ?? 'add'}'),
        actions: _a,
        removing: _removing,
        onClose: _close,
      );
    }
    return switch (_tab) {
      DockTab.keyboard => KeyboardSheet(
        key: ValueKey('kb-$_auto'),
        actions: _a,
        auto: _auto,
        onClose: _close,
        onTyped: () => _kbTyped = true,
      ),
      DockTab.keypad => KeypadSheet(
        key: const ValueKey('keypad'),
        actions: _a,
        onClose: _close,
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.height <= RemoteScreen.compactHeight;
    final settings = widget.onOpenSettings ?? () {};
    // Android Back closes an open panel first, and leaves the app only when
    // none is open.
    return PopScope(
      canPop: _tab == null && !_appSheet,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: VolumeKeys(
          onKey: (k, {bool repeat = false}) => _a.key(k, repeat: repeat),
          child: ListenableBuilder(
            listenable: _a,
            builder: (context, _) {
              final v = _a.view;
              final card = CardCopy.of(v.state) != null;
              final tint = Brand.tintFor(v.open);
              final sheet = _sheet();
              final side = compact ? 14.0 : 16.0;
              return Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: size.height * .45,
                    child: AmbientGlow(
                      color: tint,
                      visible: v.state == RemoteState.on,
                    ),
                  ),
                  // Keeps the navigation-bar inset while the phone keyboard is
                  // up, so the remote keeps its size and only the sheet moves.
                  SafeArea(
                    maintainBottomViewPadding: true,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: Column(
                          children: [
                            RemoteHeader(
                              key: const ValueKey('header'),
                              actions: _a,
                              opening: _opening,
                              onOpenSettings: settings,
                              compact: compact,
                            ),
                            if (_a.choices.isNotEmpty)
                              Padding(
                                padding: EdgeInsets.fromLTRB(side, 8, side, 0),
                                child: TvPicker(
                                  choices: _a.choices,
                                  onChoose: _a.choose,
                                ),
                              ),
                            _dim(
                              card,
                              AppRail(
                                key: const ValueKey('rail'),
                                actions: _a,
                                opening: _opening,
                                compact: compact,
                                onAdd: () => _openAppSheet(null),
                                onRemove: _openAppSheet,
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(
                                  side,
                                  compact ? 4 : 8,
                                  side,
                                  compact ? 8 : 12,
                                ),
                                child: Stack(
                                  key: const ValueKey('box'),
                                  fit: StackFit.expand,
                                  children: [
                                    _dim(
                                      card,
                                      ControlBox(actions: _a, tint: tint),
                                    ),
                                    if (card)
                                      Center(
                                        child: SingleChildScrollView(
                                          child: StateCard(
                                            actions: _a,
                                            onOpenSettings: settings,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: side),
                              child: _dim(
                                card,
                                LowerArea(
                                  actions: _a,
                                  more: _tab == DockTab.more,
                                  compact: compact,
                                ),
                              ),
                            ),
                            Padding(
                              // The web's `.dock` margins: it floats as a pill,
                              // inset a little more than the buttons above it.
                              padding: EdgeInsets.fromLTRB(
                                side + 12,
                                compact ? 10 : 12,
                                side + 12,
                                compact ? 12 : 16,
                              ),
                              child: _dim(
                                card,
                                Dock(
                                  key: const ValueKey('dock'),
                                  current: _tab,
                                  onTap: _dock,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: sheet == null,
                      child: GestureDetector(
                        onTap: _close,
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 250),
                          opacity: sheet == null ? 0 : 1,
                          child: const ColoredBox(color: Color(0x73000000)),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                    child: SafeArea(
                      top: false,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 260),
                            switchInCurve: Curves.easeOutCubic,
                            transitionBuilder: (child, anim) => SlideTransition(
                              position: Tween(
                                begin: const Offset(0, 1),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                            child: sheet ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
