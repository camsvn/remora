import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/ui/volume_keys.dart';

/// What MainActivity.kt sends when a phone volume button is pressed.
Future<void> _press(
  WidgetTester tester,
  String key, {
  bool repeat = false,
}) async {
  const codec = StandardMethodCodec();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    volumeKeysChannel.name,
    codec.encodeMethodCall(MethodCall('key', {'key': key, 'repeat': repeat})),
    (_) {},
  );
}

void main() {
  late List<(String, bool)> keys;

  Future<void> pump(WidgetTester tester, {bool enabled = true}) async {
    keys = [];
    await tester.pumpWidget(
      MaterialApp(
        home: VolumeKeys(
          enabled: enabled,
          onKey: (k, {bool repeat = false}) => keys.add((k, repeat)),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }

  testWidgets(
    'volume buttons forwarded by the Android activity reach the TV, repeats marked',
    (tester) async {
      await pump(tester);

      await _press(tester, 'KEY_VOLUP');
      await _press(tester, 'KEY_VOLUP', repeat: true);
      await _press(tester, 'KEY_VOLDOWN');

      expect(keys, [
        ('KEY_VOLUP', false),
        ('KEY_VOLUP', true),
        ('KEY_VOLDOWN', false),
      ]);
    },
  );

  testWidgets('anything other than the two volume keys is ignored', (
    tester,
  ) async {
    await pump(tester);

    await _press(tester, 'KEY_POWER');

    expect(keys, isEmpty);
  });

  testWidgets('disabled (not Android) does not listen', (tester) async {
    await pump(tester, enabled: false);

    await _press(tester, 'KEY_VOLUP');

    expect(keys, isEmpty);
  });

  testWidgets('stops listening once removed', (tester) async {
    await pump(tester);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));

    await _press(tester, 'KEY_VOLUP');

    expect(keys, isEmpty);
  });
}
