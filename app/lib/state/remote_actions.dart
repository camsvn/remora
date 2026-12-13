import 'package:flutter/foundation.dart';

import '../tv/discovery.dart';
import '../tv/protocol.dart';
import 'remote_controller.dart';
import 'store.dart';

/// What the screens read and call. [RemoteController] implements it; widget
/// tests use a fake.
abstract class RemoteActions implements Listenable {
  /// Everything the remote screen shows right now.
  RemoteView get view;
  SavedTv? get tv;
  List<SavedTv> get knownTvs;
  List<DiscoveredTv> get choices;
  List<DiscoveredTv> get discovered;
  PadMode get padMode;

  /// The app row: the built-in apps, then any the user added.
  List<RowApp> get apps;

  /// Sends [key] as a Click, or as Press/Release for a held button. A
  /// [repeat] is dropped while an earlier send is still in flight.
  Future<void> key(
    String key, {
    KeyCmd cmd = KeyCmd.click,
    bool repeat = false,
  });

  /// Turns the TV off or wakes it. Returns a message to show, or null.
  Future<String?> power();

  /// Forgets the last connection failure and tries again.
  Future<void> reconnect();

  /// Checks the Wi-Fi, the TV's address and the connection, step by step,
  /// fixing what it can; the steps show in [RemoteView.check].
  Future<void> check();

  /// One-off messages to show, such as the TV found at a new address.
  Stream<String> get notices;

  /// Replaces the text in the TV's on-screen keyboard with [value].
  Future<void> typeText(String value);

  /// Ends typing (the TV takes the text).
  Future<void> textEnd();

  /// Opens the app; returns a message to show if it failed.
  Future<String?> launch(String appId);

  /// Checks [id] with the TV and adds it to the row; throws [AppError].
  Future<RowApp> addApp(String id);

  /// Removes an added app; throws [AppError] for a built-in one.
  Future<void> removeApp(String id);

  /// Sets the TV's volume level (0–100).
  Future<void> setVolume(int level);

  Future<void> choose(DiscoveredTv t);

  /// Makes a saved TV the current one, even if it isn't answering.
  Future<void> selectSaved(SavedTv t);

  /// Removes a saved TV and its pairing.
  Future<void> forget(SavedTv t);
  Future<void> rescan();
  Future<bool> addByIp(String ip);
  Future<void> pairAgain();
  Future<void> setPadMode(PadMode m);
}
