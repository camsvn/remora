import 'dart:async';

import 'package:tv_remote/tv/tv_connection.dart';

/// A [TvLink] whose behaviour each test scripts.
class FakeLink implements TvLink {
  @override
  bool isPairing = false;

  @override
  bool isConnecting = false;

  final List<Map<String, dynamic>> sent = [];
  int closes = 0, connects = 0;

  @override
  bool isOpen = false;

  final StreamController<LinkEvent> eventsOut =
      StreamController<LinkEvent>.broadcast(sync: true);

  @override
  Stream<LinkEvent> get events => eventsOut.stream;

  /// Thrown by the next connects, if set.
  TvError? connectError;

  /// While set, connects wait for it before completing.
  Completer<void>? connectGate;

  @override
  Future<void> connect() async {
    connects++;
    isConnecting = true;
    try {
      final g = connectGate;
      if (g != null) await g.future;
      final e = connectError;
      if (e != null) throw e;
      isOpen = true;
    } finally {
      isConnecting = false;
    }
  }

  /// The TV dropped the connection.
  void drop() {
    isOpen = false;
    eventsOut.add(const LinkDropped());
  }

  /// Thrown by the next sends, if set.
  TvError? error;

  /// While set, sends wait for it before completing (a slow TV).
  Completer<void>? gate;

  /// Called on every send and close, to check their order.
  void Function(Map<String, dynamic> command)? onSend;
  void Function()? onClose;

  @override
  Future<void> send(Map<String, dynamic> command) {
    onSend?.call(command);
    // Like TvConnection: sends go out one at a time, in the order made.
    final result = _tail.then((_) async {
      final g = gate;
      if (g != null) await g.future;
      final e = error;
      if (e != null) throw e;
      sent.add(command);
    });
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _tail = Future.value();

  @override
  Future<void> close() async {
    onClose?.call();
    closes++;
    isOpen = false;
  }

  List<String> get keys => [
    for (final c in sent)
      if (c['params'] is Map &&
          (c['params'] as Map)['TypeOfRemote'] == 'SendRemoteKey')
        (c['params'] as Map)['DataOfCmd'] as String,
  ];
}
