import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/remote_controller.dart';
import 'copy.dart';
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';
import 'tv_picker.dart' show displayName;

typedef _Button = (String label, VoidCallback onTap);

/// Whether the remote shows a card: a state the TV can't take keys in, or
/// no TV chosen yet.
bool showsCard(RemoteActions a) =>
    CardCopy.of(a.view.state) != null ||
    (a.view.state == RemoteState.start && a.tv == null);

/// The card over the controls whenever the TV can't take keys (`.card`):
/// what's wrong, and what to do about it. On "Can't reach the TV" it also
/// runs and shows a connection check.
class StateCard extends StatelessWidget {
  const StateCard({
    super.key,
    required this.actions,
    this.onOpenTvs,
    this.onAddTv,
  });

  final RemoteActions actions;

  /// Opens the TVs sheet ("Switch TV").
  final VoidCallback? onOpenTvs;

  /// Opens the TVs sheet on its add-by-address form.
  final VoidCallback? onAddTv;

  VoidCallback? _action(RemoteState s) => switch (s) {
    RemoteState.pairTimeout ||
    RemoteState.denied ||
    RemoteState.noTv => actions.reconnect,
    RemoteState.unreachable => actions.check,
    RemoteState.certChanged => actions.pairAgain,
    _ => null,
  };

  void _wake() {
    Haptic.heavy.play();
    actions.power();
  }

  @override
  Widget build(BuildContext context) {
    final v = actions.view;
    if (v.state == RemoteState.start && actions.tv == null) {
      return _NoTvYet(actions: actions, onAddTv: onAddTv ?? () {});
    }
    final copy = CardCopy.of(v.state);
    if (copy == null) return const SizedBox.shrink();
    final check = v.check;
    final tvs = onOpenTvs ?? () {};
    final _Button again = ('Check again', actions.check);
    final _Button wake = ('Wake TV', _wake);
    final _Button switchTv = ('Switch TV', tvs);

    var title = copy.title;
    String? body = copy.body;
    var spin = v.state == RemoteState.waking;
    _Button? primary;
    var secondary = const <_Button>[];

    if (check != null) {
      final outcome = check.outcome;
      if (outcome == null) {
        title = 'Checking…';
        body = null;
        spin = true;
      } else {
        (title, body) = checkResultText(outcome);
        switch (outcome) {
          case CheckOutcome.notFound:
            primary = v.canWake ? wake : again;
            secondary = [if (v.canWake) again, switchTv];
          case CheckOutcome.otherTv:
            final other = check.other!;
            primary = (
              'Use ${displayName(other.info.name)}',
              () => actions.choose(other),
            );
            secondary = [again, v.canWake ? wake : switchTv];
          case CheckOutcome.refused:
            primary = again;
            secondary = [switchTv];
        }
      }
    } else if (v.state == RemoteState.unreachable) {
      body = unreachableBody(v);
      primary = again;
      secondary = [if (v.canWake) wake, switchTv];
    } else {
      final act = _action(v.state);
      if (act != null && copy.action != null) primary = (copy.action!, act);
      if (v.state == RemoteState.noTv) {
        secondary = [('Add by address', onAddTv ?? () {})];
      }
      final left = v.pairLeft;
      if (v.state == RemoteState.pairing && left != null) {
        body = '${copy.body}\n$left s left';
      }
    }
    final wide = secondary.isNotEmpty;

    return _CardShell(
      icon: copy.icon,
      spin: spin,
      spinColor: v.state == RemoteState.waking
          ? RemoteColors.live
          : RemoteColors.ink,
      title: title,
      body: body,
      children: [
        if (check != null) ...[const SizedBox(height: 16), _Steps(check.steps)],
        if (primary != null) ...[
          const SizedBox(height: 16),
          _CardButton(
            key: const ValueKey('card-action'),
            label: primary.$1,
            onTap: primary.$2,
            filled: true,
            wide: wide,
          ),
        ],
        if (secondary.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              for (final (i, b) in secondary.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _CardButton(label: b.$1, onTap: b.$2),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// The card's frame: solid glass, an icon (or spinner), title and body, then
/// whatever the state adds.
class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.icon,
    required this.title,
    required this.children,
    this.body,
    this.spin = false,
    this.spinColor = RemoteColors.ink,
  });

  final IconData icon;
  final bool spin;
  final Color spinColor;
  final String title;
  final String? body;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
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
                child: spin
                    ? Padding(
                        padding: const EdgeInsets.all(15),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: spinColor,
                        ),
                      )
                    : Icon(icon, size: 24, color: RemoteColors.ink),
              ),
              const SizedBox(height: 14),
              Text(
                title,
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
                  body!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: RemoteColors.dim,
                  ),
                ),
              ],
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}

/// No TV chosen yet: searching, or the TVs a search found to pick from.
class _NoTvYet extends StatelessWidget {
  const _NoTvYet({required this.actions, required this.onAddTv});
  final RemoteActions actions;
  final VoidCallback onAddTv;

  @override
  Widget build(BuildContext context) {
    final found = actions.choices;
    if (found.isEmpty) {
      return _CardShell(
        icon: Icons.tv_rounded,
        spin: true,
        title: 'Looking for your TV',
        body: 'Searching this Wi-Fi for Samsung TVs. Keep the TV switched on.',
        children: [
          const SizedBox(height: 16),
          _CardButton(label: 'Add by address', onTap: onAddTv, wide: true),
        ],
      );
    }
    return _CardShell(
      icon: Icons.tv_rounded,
      title: 'Which TV is this remote for?',
      body: found.length == 1
          ? 'Found a TV on this Wi-Fi.'
          : 'Found ${found.length} TVs on this Wi-Fi.',
      children: [
        const SizedBox(height: 16),
        for (final (i, d) in found.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          Semantics(
            button: true,
            child: GestureDetector(
              key: ValueKey('choice-${d.ip}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptic.tap.play();
                actions.choose(d);
              },
              child: GlassSurface(
                radius: 16,
                shadow: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.tv_rounded,
                        size: 20,
                        color: RemoteColors.ink,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayName(d.info.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              d.ip,
                              style: const TextStyle(
                                fontSize: 12,
                                color: RemoteColors.dim,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: RemoteColors.dim,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        _CardButton(label: 'Add by address', onTap: onAddTv, wide: true),
      ],
    );
  }
}

class _CardButton extends StatelessWidget {
  const _CardButton({
    super.key,
    required this.label,
    required this.onTap,
    this.filled = false,
    this.wide = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool filled;
  final bool wide;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Haptic.tap.play();
        onTap();
      },
      child: Container(
        height: 44,
        width: wide ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: filled ? RemoteColors.ink : const Color(0x0FFFFFFF),
          border: filled ? null : Border.all(color: const Color(0x1AFFFFFF)),
          borderRadius: BorderRadius.circular(22),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 14,
              fontWeight: filled ? FontWeight.w600 : FontWeight.w500,
              color: filled ? RemoteColors.night : RemoteColors.ink,
            ),
          ),
        ),
      ),
    ),
  );
}

/// A check's steps, each with what it found.
class _Steps extends StatelessWidget {
  const _Steps(this.steps);
  final List<CheckStep> steps;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    decoration: BoxDecoration(
      color: const Color(0x0AFFFFFF),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, s) in steps.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          _StepRow(s),
        ],
      ],
    ),
  );
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.step);
  final CheckStep step;

  @override
  Widget build(BuildContext context) {
    final (label, detail) = checkStepText(step);
    final color = switch (step.status) {
      CheckStatus.passed => RemoteColors.live,
      CheckStatus.failed => RemoteColors.power,
      CheckStatus.running => RemoteColors.amber,
      CheckStatus.waiting => RemoteColors.dim,
    };
    final mark = switch (step.status) {
      CheckStatus.running => const Padding(
        padding: EdgeInsets.all(2),
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: RemoteColors.amber,
        ),
      ),
      CheckStatus.passed => const Icon(
        Icons.check_circle_outline_rounded,
        size: 18,
        color: RemoteColors.live,
      ),
      CheckStatus.failed => const Icon(
        Icons.cancel_outlined,
        size: 18,
        color: RemoteColors.power,
      ),
      CheckStatus.waiting => const Icon(
        Icons.radio_button_unchecked_rounded,
        size: 18,
        color: Color(0xFF4A4850),
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: SizedBox(width: 18, height: 18, child: mark),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 13.5, height: 1.35)),
              if (detail.isNotEmpty)
                Text(
                  detail,
                  style: TextStyle(fontSize: 12, height: 1.4, color: color),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
