/// Wire format of the Samsung Tizen remote-control API (2016+ TVs).
///
/// Pure functions only: building commands and parsing TV messages. Mirrors the
/// laptop script `web/samsung_remote.py`, which works against the household Q60.
library;

import 'dart:convert';

/// Name shown in the TV's Device Connection Manager list, one entry per phone.
String remoteName(String phoneModel) => 'Remora ($phoneModel)';

/// The TV's control channel. [token] is omitted until the TV has issued one.
Uri controlUri(
  String ip, {
  required String name,
  String? token,
  int port = 8002,
}) {
  final query =
      'name=${Uri.encodeQueryComponent(base64.encode(utf8.encode(name)))}'
      '${token == null ? '' : '&token=${Uri.encodeQueryComponent(token)}'}';
  return Uri.parse(
    'wss://$ip:$port/api/v2/channels/samsung.remote.control?$query',
  );
}

final _keyPattern = RegExp(r'^KEY_[A-Z0-9_]+$');

bool isValidKey(String key) => _keyPattern.hasMatch(key);

/// How a key is sent: one Click, or Press now and Release when the finger
/// lifts, so the TV runs its own repeat while a button is held.
enum KeyCmd {
  click('Click'),
  press('Press'),
  release('Release');

  const KeyCmd(this.wire);
  final String wire;
}

Map<String, dynamic> keyCommand(String key, {KeyCmd cmd = KeyCmd.click}) => {
  'method': 'ms.remote.control',
  'params': {
    'Cmd': cmd.wire,
    'DataOfCmd': key,
    'Option': 'false',
    'TypeOfRemote': 'SendRemoteKey',
  },
};

/// Replaces the text in the TV's on-screen keyboard with [text]. Base64 of
/// the UTF-8 bytes, so Malayalam and emoji survive.
Map<String, dynamic> textCommand(String text) => {
  'method': 'ms.remote.control',
  'params': {
    'Cmd': base64.encode(utf8.encode(text)),
    'DataOfCmd': 'base64',
    'TypeOfRemote': 'SendInputString',
  },
};

/// Ends typing: the TV takes the text and closes its keyboard input.
Map<String, dynamic> textEndCommand() => {
  'method': 'ms.remote.control',
  'params': {'TypeOfRemote': 'SendInputEnd'},
};

/// True when the TV opened (or updated) its on-screen keyboard, false when it
/// closed it, null for any other message.
bool? parseImeEvent(Map<String, dynamic> msg) => switch (msg['event']) {
  'ms.remote.imeStart' || 'ms.remote.imeUpdate' => true,
  'ms.remote.imeEnd' => false,
  _ => null,
};

final _appIdPattern = RegExp(r'^(?!\.+$)[A-Za-z0-9._]{1,64}$');

/// The web remote's `valid_app_id`, minus IDs made only of dots: `Uri`
/// collapses `/applications/..` to `/api/v2/`, which answers 200.
bool isValidAppId(String id) => _appIdPattern.hasMatch(id);

/// One tile in the app row. [appId] is null for an app with no known ID yet
/// (shown dimmed); [added] marks one the user added with **+**.
class RowApp {
  const RowApp(this.name, this.appId, {this.added = false});
  final String name;
  final String? appId;
  final bool added;
}

/// The web remote's built-in row (`APPS` in `web/samsung_remote.py`). The Q60
/// never answers `ed.installedApp.get`, so the row is fixed plus added apps.
const List<RowApp> builtInApps = [
  RowApp('Netflix', '3201907018807'),
  RowApp('Hotstar', null),
  RowApp('Prime Video', '3201910019365'),
  RowApp('Stremio', '3202306031311'),
  RowApp('YouTube', '111299001912'),
];

sealed class ChannelEvent {
  const ChannelEvent();
}

class ChannelConnected extends ChannelEvent {
  const ChannelConnected(this.token);
  final String? token;
}

class ChannelUnauthorized extends ChannelEvent {
  const ChannelUnauthorized();
}

class ChannelTimedOut extends ChannelEvent {
  const ChannelTimedOut();
}

class ChannelOther extends ChannelEvent {
  const ChannelOther();
}

ChannelEvent parseChannelEvent(Map<String, dynamic> msg) {
  switch (msg['event']) {
    case 'ms.channel.connect':
      final data = msg['data'];
      final token = data is Map ? data['token'] : null;
      return ChannelConnected(token?.toString());
    case 'ms.channel.unauthorized':
      return const ChannelUnauthorized();
    case 'ms.channel.timeOut':
      return const ChannelTimedOut();
    default:
      return const ChannelOther();
  }
}
