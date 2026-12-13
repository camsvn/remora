import 'package:flutter/material.dart';

import '../state/remote_controller.dart';
import 'tv_picker.dart' show displayName;

/// What a state card says (the web remote's `CARDS`, minus the laptop one,
/// plus the three states only a phone has).
class CardCopy {
  const CardCopy(this.icon, this.title, this.body, this.action, this.short);
  final IconData icon;
  final String title;
  final String? body;

  /// The card's button, if it has one.
  final String? action;

  /// The header's status line for this state.
  final String short;

  static CardCopy? of(RemoteState s) => switch (s) {
    RemoteState.pairing => const CardCopy(
      Icons.tv_rounded,
      'Press Allow on the TV',
      "Use the TV's own remote. This phone is asking to control it.",
      null,
      'Waiting for the TV',
    ),
    RemoteState.pairTimeout => const CardCopy(
      Icons.tv_rounded,
      'Nobody pressed Allow',
      'The request timed out on the TV.',
      'Ask again',
      'Not paired',
    ),
    RemoteState.denied => const CardCopy(
      Icons.lock_outline_rounded,
      'The TV blocked this remote',
      'Allow it on the TV: Settings › General › External Device Manager › '
          'Device Connection Manager › Device List.',
      'Try again',
      'Blocked',
    ),
    RemoteState.off => const CardCopy(
      Icons.power_settings_new_rounded,
      'The TV is off',
      'Tap the green power button to turn it on.',
      null,
      'Off',
    ),
    RemoteState.waking => const CardCopy(
      Icons.power_settings_new_rounded,
      'Turning the TV on…',
      'This takes a few seconds. Extra taps on power are ignored until it answers.',
      null,
      'Turning on…',
    ),
    RemoteState.unreachable => const CardCopy(
      Icons.wifi_rounded,
      "Can't reach the TV",
      "Check it's plugged in and on the same Wi-Fi. If it's off, the power "
          'button tries to wake it.',
      'Try again',
      'Not found',
    ),
    RemoteState.noWifi => const CardCopy(
      Icons.wifi_off_rounded,
      'Connect to the same Wi-Fi as the TV',
      'This phone needs to be on the home Wi-Fi to reach the TV.',
      null,
      'No Wi-Fi',
    ),
    RemoteState.noTv => const CardCopy(
      Icons.tv_off_rounded,
      'No TV found',
      'Turn the TV on and check this phone is on the same Wi-Fi, or add the '
          'TV by its address.',
      'Search again',
      'No TV',
    ),
    RemoteState.certChanged => const CardCopy(
      Icons.gpp_maybe_outlined,
      "This TV's identity changed",
      'Pair again to trust it, then press Allow on the TV.',
      'Pair again',
      'Pair again',
    ),
    RemoteState.start || RemoteState.on => null,
  };
}

/// "12 min ago", for when the TV last answered.
String ago(Duration d) {
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  return '${d.inHours} h ago';
}

/// What "Can't reach the TV" says about where the app looked.
String unreachableBody(RemoteView v) {
  final where = v.answers
      ? 'The TV answers at ${v.ip}, but the remote connection keeps failing.'
      : "It didn't answer at ${v.ip}.";
  final seen = v.lastSeen;
  return seen == null ? where : '$where Last connected ${ago(seen)}.';
}

/// One line of a connection check: what it looked at, and what it found.
(String label, String detail) checkStepText(CheckStep s) {
  final label = switch (s.kind) {
    CheckKind.wifi => "This phone's Wi-Fi",
    CheckKind.address => 'The TV at ${s.ip}',
    CheckKind.link => 'The remote connection',
    CheckKind.search => 'The rest of this Wi-Fi',
  };
  final detail = switch ((s.kind, s.status)) {
    (_, CheckStatus.waiting) => '',
    (CheckKind.wifi, CheckStatus.running) => 'Checking…',
    (CheckKind.address, CheckStatus.running) => 'Asking…',
    (CheckKind.link, CheckStatus.running) => 'Connecting…',
    (CheckKind.search, CheckStatus.running) => 'Searching…',
    (CheckKind.wifi || CheckKind.link, CheckStatus.passed) => 'Connected',
    (CheckKind.address, CheckStatus.passed) => 'Answered',
    (CheckKind.search, CheckStatus.passed) => 'Found it',
    (CheckKind.wifi, CheckStatus.failed) => 'Not connected',
    (CheckKind.address, CheckStatus.failed) => 'No answer',
    (CheckKind.link, CheckStatus.failed) => 'Refused',
    (CheckKind.search, CheckStatus.failed) =>
      s.name != null ? 'Found ${displayName(s.name!)} only' : 'Not found',
  };
  return (label, detail);
}

/// Title and body of a finished check's card.
(String, String) checkResultText(CheckOutcome o) => switch (o) {
  CheckOutcome.notFound => (
    "Still can't find the TV",
    "It may be unplugged or on another Wi-Fi. If it's in standby, waking it "
        'can bring it back.',
  ),
  CheckOutcome.otherTv => (
    "This TV isn't answering",
    'Another TV is on this Wi-Fi. Switch to it, or keep trying this one.',
  ),
  CheckOutcome.refused => (
    "The TV answers but won't connect",
    'Restart the TV with its own remote, then check again.',
  ),
};
