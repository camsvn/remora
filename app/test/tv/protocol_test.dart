import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/protocol.dart';

void main() {
  test('remoteName includes the phone model', () {
    expect(remoteName('Pixel 7'), 'Remora (Pixel 7)');
  });

  test('controlUri encodes name and adds token only when present', () {
    final u = controlUri('192.168.1.5', name: 'Remora (Pixel 7)');
    expect(
      u.toString(),
      startsWith(
        'wss://192.168.1.5:8002/api/v2/channels/samsung.remote.control?name=',
      ),
    );
    expect(
      utf8.decode(base64.decode(u.queryParameters['name']!)),
      'Remora (Pixel 7)',
    );
    expect(u.queryParameters.containsKey('token'), isFalse);
    expect(
      controlUri('h', name: 'n', token: 'abc').queryParameters['token'],
      'abc',
    );
    expect(controlUri('h', name: 'n', port: 1234).port, 1234);
  });

  test('keyCommand matches the TV wire format', () {
    expect(keyCommand('KEY_UP'), {
      'method': 'ms.remote.control',
      'params': {
        'Cmd': 'Click',
        'DataOfCmd': 'KEY_UP',
        'Option': 'false',
        'TypeOfRemote': 'SendRemoteKey',
      },
    });
  });

  test('isValidKey', () {
    expect(isValidKey('KEY_VOLUP'), isTrue);
    expect(isValidKey('KEY_5'), isTrue);
    expect(isValidKey('KEY_up'), isFalse);
    expect(isValidKey('POWER'), isFalse);
    expect(isValidKey('KEY_UP;rm'), isFalse);
  });

  test('keyCommand sends Press and Release when asked', () {
    expect(
      keyCommand('KEY_RIGHT', cmd: KeyCmd.press)['params']['Cmd'],
      'Press',
    );
    expect(
      keyCommand('KEY_RIGHT', cmd: KeyCmd.release)['params']['Cmd'],
      'Release',
    );
    expect(keyCommand('KEY_RIGHT')['params']['Cmd'], 'Click');
  });

  test('textCommand base64-encodes UTF-8 and sends the whole text', () {
    final cmd = textCommand('മലയാളം 👍');
    expect(cmd['method'], 'ms.remote.control');
    expect(
      utf8.decode(base64.decode(cmd['params']['Cmd'] as String)),
      'മലയാളം 👍',
    );
    expect(cmd['params']['DataOfCmd'], 'base64');
    expect(cmd['params']['TypeOfRemote'], 'SendInputString');
  });

  test('textEndCommand closes the TV keyboard input', () {
    expect(textEndCommand(), {
      'method': 'ms.remote.control',
      'params': {'TypeOfRemote': 'SendInputEnd'},
    });
  });

  test('parseImeEvent follows the TV keyboard', () {
    expect(parseImeEvent({'event': 'ms.remote.imeStart'}), isTrue);
    expect(parseImeEvent({'event': 'ms.remote.imeUpdate'}), isTrue);
    expect(parseImeEvent({'event': 'ms.remote.imeEnd'}), isFalse);
    expect(parseImeEvent({'event': 'ms.channel.connect'}), isNull);
  });

  test('isValidAppId matches the web rule', () {
    expect(isValidAppId('3201907018807'), isTrue);
    expect(isValidAppId('org.tizen.browser'), isTrue);
    expect(isValidAppId(''), isFalse);
    expect(isValidAppId('a/b'), isFalse);
    expect(isValidAppId('a' * 65), isFalse);
  });

  test('isValidAppId refuses dot-only IDs, which the URL would collapse', () {
    // Uri turns /applications/.. into /api/v2/, the TV's own info.
    expect(isValidAppId('..'), isFalse);
    expect(isValidAppId('.'), isFalse);
    expect(isValidAppId('...'), isFalse);
    expect(isValidAppId('a.b'), isTrue);
  });

  test('builtInApps are the web row, in order', () {
    expect(builtInApps.map((a) => a.appId), [
      '3201907018807',
      null,
      '3201910019365',
      '3202306031311',
      '111299001912',
    ]);
    expect(builtInApps[1].name, 'Hotstar');
    expect(builtInApps.any((a) => a.added), isFalse);
  });

  test('parseChannelEvent', () {
    expect(
      (parseChannelEvent({
                'event': 'ms.channel.connect',
                'data': {'token': '123'},
              })
              as ChannelConnected)
          .token,
      '123',
    );
    expect(
      (parseChannelEvent({'event': 'ms.channel.connect'}) as ChannelConnected)
          .token,
      isNull,
    );
    expect(
      parseChannelEvent({'event': 'ms.channel.unauthorized'}),
      isA<ChannelUnauthorized>(),
    );
    expect(
      parseChannelEvent({'event': 'ms.channel.timeOut'}),
      isA<ChannelTimedOut>(),
    );
    expect(
      parseChannelEvent({'event': 'ms.channel.clientConnect'}),
      isA<ChannelOther>(),
    );
  });
}
