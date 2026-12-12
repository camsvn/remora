import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/remote_controller.dart';
import 'copy.dart';
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';

/// The card over the controls whenever the TV can't take keys (`.card`):
/// what's wrong, and the one thing to do about it.
class StateCard extends StatelessWidget {
  const StateCard({
    super.key,
    required this.actions,
    required this.onOpenSettings,
  });

  final RemoteActions actions;
  final VoidCallback onOpenSettings;

  VoidCallback? _action(RemoteState s) => switch (s) {
    RemoteState.pairTimeout ||
    RemoteState.denied ||
    RemoteState.unreachable => actions.reconnect,
    RemoteState.certChanged => actions.pairAgain,
    RemoteState.noTv => onOpenSettings,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final v = actions.view;
    final copy = CardCopy.of(v.state);
    if (copy == null) return const SizedBox.shrink();
    final left = v.pairLeft;
    final body = v.state == RemoteState.pairing && left != null
        ? '${copy.body}\n$left s left'
        : copy.body;
    final act = _action(v.state);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: DecoratedBox(
        // Solid underneath, so the dimmed controls don't show through.
        decoration: BoxDecoration(
          color: const Color(0xFF1D1C21),
          borderRadius: BorderRadius.circular(24),
        ),
        child: GlassSurface(
          radius: 24,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    color: Color(0x14FFFFFF),
                    shape: BoxShape.circle,
                  ),
                  child: v.state == RemoteState.waking
                      ? const Padding(
                          padding: EdgeInsets.all(15),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: RemoteColors.live,
                          ),
                        )
                      : Icon(copy.icon, size: 24, color: RemoteColors.ink),
                ),
                const SizedBox(height: 14),
                Text(
                  copy.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
                if (body != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    body,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: RemoteColors.dim,
                    ),
                  ),
                ],
                if (act != null && copy.action != null) ...[
                  const SizedBox(height: 16),
                  Semantics(
                    button: true,
                    child: GestureDetector(
                      key: const ValueKey('card-action'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        Haptic.tap.play();
                        act();
                      },
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        decoration: BoxDecoration(
                          color: RemoteColors.ink,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          copy.action!,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: RemoteColors.night,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
