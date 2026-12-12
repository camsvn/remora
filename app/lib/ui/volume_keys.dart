import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// MainActivity.kt consumes the phone's volume buttons while the app is in
/// the foreground (so the phone's own volume doesn't change) and forwards them
/// here as `key({key, repeat})`. Flutter's normal key events never see them on
/// Android: the system handles volume before the Flutter view.
const volumeKeysChannel = MethodChannel('tvremote/volume_keys');

/// While [child] is on screen, the phone's volume buttons send
/// `KEY_VOLUP`/`KEY_VOLDOWN` to the TV. Holding a button repeats; those
/// repeats are marked so they are dropped while a send is in flight.
class VolumeKeys extends StatefulWidget {
  VolumeKeys({
    super.key,
    required this.onKey,
    required this.child,
    bool? enabled,
  }) : enabled = enabled ?? Platform.isAndroid;

  final void Function(String key, {bool repeat}) onKey;
  final Widget child;

  /// Android only for now; iOS does not let apps take over the volume buttons.
  final bool enabled;

  @override
  State<VolumeKeys> createState() => _VolumeKeysState();
}

class _VolumeKeysState extends State<VolumeKeys> {
  static const _keys = {'KEY_VOLUP', 'KEY_VOLDOWN'};

  @override
  void initState() {
    super.initState();
    if (widget.enabled) volumeKeysChannel.setMethodCallHandler(_onCall);
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'key' || call.arguments is! Map) return;
    final args = call.arguments as Map;
    final key = args['key'];
    if (key is! String || !_keys.contains(key)) return;
    widget.onKey(key, repeat: args['repeat'] == true);
  }

  @override
  void dispose() {
    if (widget.enabled) volumeKeysChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
