import 'package:flutter/material.dart';

import '../state/remote_controller.dart';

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
          'TV in Settings.',
      'Open Settings',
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
