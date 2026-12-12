import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cert_policy.dart';
import 'protocol.dart';

/// Why a command could not reach the TV. Each maps to a plain-language message.
sealed class TvError implements Exception {
  const TvError();
}

/// TV off, wrong Wi-Fi, or the connection broke and could not be restored.
class TvUnreachable extends TvError {
  const TvUnreachable();
}

/// The TV has this phone blocked (Device Connection Manager › Device List).
class TvDenied extends TvError {
  const TvDenied();
}

/// Nobody pressed Allow on the TV in time.
class TvAllowTimeout extends TvError {
  const TvAllowTimeout();
}

/// The TV presented a different certificate from the one pinned at pairing.
class TvCertChanged extends TvError {
  const TvCertChanged();
}

/// Something the TV's control channel reported on its own.
sealed class LinkEvent {
  const LinkEvent();
}

/// The TV opened ([open] true) or closed its on-screen keyboard.
class ImeChanged extends LinkEvent {
  const ImeChanged(this.open);
  final bool open;
}

/// An open connection closed without [TvLink.close] (TV off, Wi-Fi lost, the
/// TV restarted its server).
class LinkDropped extends LinkEvent {
  const LinkDropped();
}

/// A live link to one TV's control channel.
abstract class TvLink {
  /// True while the TV is showing (or about to show) its Allow prompt.
  bool get isPairing;

  /// True from the moment a connection attempt starts until the TV has
  /// answered it (this includes [isPairing]). Presses made meanwhile are
  /// dropped rather than queued to fire late.
  bool get isConnecting;

  /// True while the control channel is connected and paired.
  bool get isOpen;

  /// Keyboard and drop events; see [LinkEvent].
  Stream<LinkEvent> get events;

  /// Opens the connection without sending anything (shows the Allow prompt
  /// on first pairing). Throws the same [TvError]s as [send].
  Future<void> connect();

  /// Sends one command; throws a [TvError] if it could not be delivered.
  Future<void> send(Map<String, dynamic> command);

  /// Ends the link for good: an attempt in progress is abandoned, and every
  /// later [send] throws [TvUnreachable].
  Future<void> close();
}

/// [TvLink] over the TV's TLS WebSocket (port 8002).
///
/// Connects lazily, keeps the socket open, serialises sends, and re-opens a
/// broken connection once before giving up.
class TvConnection implements TvLink {
  TvConnection({
    required this.ip,
    required this.deviceName,
    this._token,
    String? pinnedFingerprint,
    required this.onPaired,
    this.port = 8002,
    this.allowTimeout = const Duration(seconds: 30),
  }) : _fingerprint = pinnedFingerprint;

  final String ip;
  final String deviceName;
  final int port;
  final Duration allowTimeout;

  /// Called when the TV accepts this phone: its token (if it issued one) and
  /// the certificate fingerprint to pin.
  final void Function(String? token, String fingerprint) onPaired;

  String? _token;
  String? _fingerprint;
  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  bool _pairing = false;
  bool _connecting = false;
  bool _closed = false;
  Completer<ChannelEvent>? _handshake;
  Future<void> _tail = Future.value();
  final _events = StreamController<LinkEvent>.broadcast();

  @override
  bool get isPairing => _pairing;

  @override
  bool get isConnecting => _connecting;

  @override
  bool get isOpen => !_closed && _ws?.readyState == WebSocket.open;

  @override
  Stream<LinkEvent> get events => _events.stream;

  @override
  Future<void> connect() {
    if (!_closed && _ws?.readyState != WebSocket.open) _connecting = true;
    return _serial(() async {
      await _open();
    });
  }

  @override
  Future<void> send(Map<String, dynamic> command) {
    // Flag the connect now, not when the queued op starts, so a press made in
    // the meantime is already dropped.
    if (!_closed && _ws?.readyState != WebSocket.open) _connecting = true;
    return _serial(() async {
      for (var attempt = 1; ; attempt++) {
        try {
          (await _open()).add(jsonEncode(command));
          return;
        } on TvUnreachable {
          await _drop();
          if (attempt == 2 || _closed) rethrow;
        }
      }
    });
  }

  @override
  Future<void> close() async {
    _closed = true;
    _connecting = false;
    final h = _handshake;
    if (h != null && !h.isCompleted) h.completeError(const TvUnreachable());
    await _drop();
    await _events.close();
  }

  /// Runs [op] after every earlier operation has finished.
  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<WebSocket> _open() async {
    if (_closed) throw const TvUnreachable();
    final current = _ws;
    if (current != null && current.readyState == WebSocket.open) return current;
    await _drop();
    return _connect();
  }

  Future<WebSocket> _connect() async {
    _connecting = true;
    try {
      return await _handshakeWithTv();
    } finally {
      _connecting = false;
      _handshake = null;
    }
  }

  Future<WebSocket> _handshakeWithTv() async {
    final policy = CertPolicy(
      tvIp: ip,
      port: port,
      pinnedFingerprint: _fingerprint,
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = policy.accept;
    final uri = controlUri(ip, name: deviceName, token: _token, port: port);

    final WebSocket ws;
    try {
      ws = await WebSocket.connect(
        uri.toString(),
        customClient: client,
      ).timeout(const Duration(seconds: 8));
    } on HandshakeException {
      // Only a refused pin means the certificate changed; a connection that
      // broke mid-handshake is just unreachable.
      throw policy.rejectedPin ? const TvCertChanged() : const TvUnreachable();
    } catch (_) {
      throw const TvUnreachable();
    }
    if (_closed) {
      unawaited(ws.close().catchError((_) {}));
      throw const TvUnreachable();
    }
    ws.pingInterval = const Duration(seconds: 5);

    // The TV answers with connect / unauthorized / timeOut; while waiting it
    // shows the Allow prompt on first pairing.
    final handshake = _handshake = Completer<ChannelEvent>();
    _pairing = true;
    _sub = ws.listen(
      (data) {
        final msg = _decode(data);
        if (msg == null) return;
        if (!handshake.isCompleted) {
          final event = parseChannelEvent(msg);
          if (event is! ChannelOther) handshake.complete(event);
          return;
        }
        final ime = parseImeEvent(msg);
        if (ime != null) _emit(ImeChanged(ime));
      },
      onDone: () {
        if (!handshake.isCompleted) {
          handshake.completeError(const TvUnreachable());
        }
        if (identical(_ws, ws)) {
          _ws = null;
          if (!_closed) _emit(const LinkDropped());
        }
      },
      onError: (_) {},
      cancelOnError: false,
    );

    final ChannelEvent event;
    try {
      event = await handshake.future.timeout(
        allowTimeout,
        onTimeout: () => const ChannelTimedOut(),
      );
    } catch (_) {
      _pairing = false;
      await _closeSocket(ws);
      rethrow;
    }
    _pairing = false;
    if (_closed) {
      await _closeSocket(ws);
      throw const TvUnreachable();
    }

    switch (event) {
      case ChannelConnected(:final token):
        if (token != null) _token = token;
        final fp = policy.seenFingerprint;
        if (fp != null) {
          _fingerprint = fp;
          onPaired(token, fp);
        }
        _ws = ws;
        return ws;
      case ChannelUnauthorized():
        await _closeSocket(ws);
        throw const TvDenied();
      case ChannelTimedOut():
      case ChannelOther():
        await _closeSocket(ws);
        throw const TvAllowTimeout();
    }
  }

  void _emit(LinkEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  Map<String, dynamic>? _decode(dynamic data) {
    if (data is! String) return null;
    try {
      final msg = jsonDecode(data);
      return msg is Map<String, dynamic> ? msg : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _closeSocket(WebSocket ws) async {
    await _sub?.cancel();
    _sub = null;
    try {
      await ws.close().timeout(const Duration(seconds: 1));
    } catch (_) {}
  }

  Future<void> _drop() async {
    final ws = _ws;
    _ws = null;
    if (ws != null) await _closeSocket(ws);
  }
}
