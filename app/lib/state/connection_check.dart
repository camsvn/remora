import 'package:flutter/foundation.dart';

import '../tv/discovery.dart';

/// What one step of a connection check looked at.
enum CheckKind {
  /// This phone's Wi-Fi.
  wifi,

  /// The TV at its saved address.
  address,

  /// The remote connection, when the TV answered.
  link,

  /// The rest of the Wi-Fi, when the TV didn't answer.
  search,
}

enum CheckStatus { waiting, running, passed, failed }

/// How a finished check ended, when it didn't simply fix things.
enum CheckOutcome {
  /// The TV answers but the remote connection fails.
  refused,

  /// The TV isn't there, but another TV is.
  otherTv,

  /// No TV anywhere on the Wi-Fi.
  notFound,
}

@immutable
class CheckStep {
  const CheckStep(this.kind, this.status, {this.ip, this.name});
  final CheckKind kind;
  final CheckStatus status;

  /// The address asked ([CheckKind.address]).
  final String? ip;

  /// Another TV's name, when the search found only that one.
  final String? name;

  CheckStep as(CheckStatus s, {String? name}) =>
      CheckStep(kind, s, ip: ip, name: name ?? this.name);
}

/// "Check again" on the can't-reach card: each step and, once done, how it
/// ended. A check that fixes things (connected, found at a new address, or
/// the TV in standby) ends without an outcome and is cleared.
@immutable
class ConnectionCheck {
  const ConnectionCheck({required this.steps, this.outcome, this.other});
  final List<CheckStep> steps;
  final CheckOutcome? outcome;

  /// The other TV found, for [CheckOutcome.otherTv].
  final DiscoveredTv? other;

  bool get running => outcome == null;
}
