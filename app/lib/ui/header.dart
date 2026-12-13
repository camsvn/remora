import 'dart:async';

import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/remote_controller.dart';
import '../tv/protocol.dart';
import 'copy.dart';
import 'remote_key.dart';
import 'theme.dart';
import 'tv_picker.dart' show displayName;

/// The app being opened right now, for "Opening Netflix…". Clears itself
/// after 8 s, or once the TV reports that app open.
class Opening extends ValueNotifier<RowApp?> {
  Opening() : super(null);
  Timer? _t;

  void start(RowApp app) {
    _t?.cancel();
    value = app;
    _t = Timer(const Duration(seconds: 8), clear);
  }

  void clear() {
    _t?.cancel();
    value = null;
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }
}

/// The status line under the TV name.
String statusLine(RemoteActions a, RowApp? opening) {
  final v = a.view;
  if (v.state == RemoteState.start) {
    if (a.tv != null) return 'Connecting…';
    return a.choices.isEmpty ? 'Looking for TVs…' : 'Choose a TV';
  }
  if (v.check?.running ?? false) return 'Checking…';
  if (v.state != RemoteState.on) return CardCopy.of(v.state)!.short;
  if (opening != null && opening.appId != v.open) {
    return 'Opening ${opening.name}…';
  }
  final id = v.open;
  if (id == null) return 'Home screen';
  final open = a.apps.where((x) => x.appId == id).firstOrNull;
  return open != null ? '${open.name} is open' : 'Home screen';
}

/// TV name, status line with its dot, the Settings gear and power (`.top`).
class RemoteHeader extends StatelessWidget {
  const RemoteHeader({
    super.key,
    required this.actions,
    required this.opening,
    required this.onOpenSettings,
    this.onOpenTvs,
    this.updateReady = false,
    this.compact = false,
  });

  final RemoteActions actions;
  final Opening opening;
  final VoidCallback onOpenSettings;

  /// Opens the TVs sheet, from a tap on the TV's name.
  final VoidCallback? onOpenTvs;

  /// A new version is ready: a dot on the gear.
  final bool updateReady;
  final bool compact;

  Future<void> _power(BuildContext context) async {
    // Without Wi-Fi there is no TV to reach, and no wake signal gets out.
    if (actions.view.state == RemoteState.noWifi) return;
    Haptic.heavy.play();
    final msg = await actions.power();
    if (msg != null && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([actions, opening]),
      builder: (context, _) {
        final st = actions.view.state;
        final o = opening.value;
        if (o != null && o.appId != null && o.appId == actions.view.open) {
          // The TV caught up; let the line say it's open.
          WidgetsBinding.instance.addPostFrameCallback((_) => opening.clear());
        }
        final dot = switch (st) {
          RemoteState.on => RemoteColors.live,
          RemoteState.waking || RemoteState.pairing => RemoteColors.amber,
          _ when actions.view.check?.running ?? false => RemoteColors.amber,
          _ => const Color(0xFF6B6870),
        };
        return Padding(
          padding: EdgeInsets.fromLTRB(14, compact ? 12 : 16, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  hint: 'Switch TV',
                  child: GestureDetector(
                    key: const ValueKey('tv-name'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpenTvs == null
                        ? null
                        : () {
                            Haptic.tick.play();
                            onOpenTvs!();
                          },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  displayName(actions.view.name),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(
                                Icons.expand_more_rounded,
                                size: 18,
                                color: RemoteColors.dim,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Container(
                                key: const ValueKey('status-dot'),
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: dot,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 250),
                                  child: Text(
                                    statusLine(actions, opening.value),
                                    key: ValueKey(
                                      statusLine(actions, opening.value),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: RemoteColors.dim,
                                    ),
                                  ),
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
              IconButton(
                tooltip: updateReady
                    ? 'App settings, update ready'
                    : 'App settings',
                onPressed: onOpenSettings,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(
                      Icons.settings_outlined,
                      color: RemoteColors.dim,
                      size: 21,
                    ),
                    if (updateReady)
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          key: const ValueKey('update-dot'),
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: RemoteColors.live,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              _PowerButton(state: st, onTap: () => _power(context)),
            ],
          ),
        );
      },
    );
  }
}

class _PowerButton extends StatelessWidget {
  const _PowerButton({required this.state, required this.onTap});
  final RemoteState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final green =
        state == RemoteState.off ||
        state == RemoteState.unreachable ||
        state == RemoteState.waking;
    final fg = green ? RemoteColors.live : RemoteColors.power;
    return Semantics(
      button: true,
      label: 'Power',
      child: GestureDetector(
        key: const ValueKey('power'),
        onTap: onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 300),
          opacity: state == RemoteState.start ? .3 : 1,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: green
                      ? const Color(0xFF1F3A2F)
                      : const Color(0xFF2C1F22),
                  boxShadow: green && state != RemoteState.waking
                      ? const [
                          BoxShadow(color: Color(0x404FD8A4), blurRadius: 12),
                        ]
                      : null,
                ),
                child: Icon(
                  Icons.power_settings_new_rounded,
                  color: fg,
                  size: 20,
                ),
              ),
              if (state == RemoteState.waking)
                const SizedBox(
                  width: 52,
                  height: 52,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: RemoteColors.live,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
