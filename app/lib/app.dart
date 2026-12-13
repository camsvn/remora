import 'package:flutter/material.dart';

import 'state/remote_controller.dart';
import 'ui/remote_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';
import 'update/updater.dart';

/// Root widget: starts the controller and follows the app lifecycle, so the
/// TV connection closes in the background and reconnects on return.
class TvRemoteApp extends StatefulWidget {
  const TvRemoteApp({
    super.key,
    required this.controller,
    required this.appVersion,
    this.updates,
  });
  final RemoteController controller;

  /// Checks GitHub for a new version at launch and on return to the app.
  final Updater? updates;

  /// `version+build` from pubspec, shown in Settings.
  final String appVersion;

  @override
  State<TvRemoteApp> createState() => _TvRemoteAppState();
}

class _TvRemoteAppState extends State<TvRemoteApp> with WidgetsBindingObserver {
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.start();
    widget.updates?.checkIfDue();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_paused) {
      _paused = true;
      widget.controller.onPaused();
    } else if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      widget.controller.onResumed();
      widget.updates?.checkIfDue();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Remora',
      debugShowCheckedModeBanner: false,
      theme: remoteTheme(),
      home: Builder(
        builder: (context) => RemoteScreen(
          actions: widget.controller,
          updates: widget.updates,
          onOpenSettings: () => Navigator.of(context).push<Object?>(
            MaterialPageRoute<Object?>(
              builder: (_) => SettingsScreen(
                actions: widget.controller,
                appVersion: widget.appVersion,
                updates: widget.updates,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
