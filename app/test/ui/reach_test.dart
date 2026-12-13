import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/tv/discovery.dart';
import 'package:tv_remote/tv/tv_info.dart';
import 'package:tv_remote/ui/remote_screen.dart';
import 'package:tv_remote/ui/state_card.dart';
import 'package:tv_remote/ui/theme.dart';
import 'package:tv_remote/ui/tv_sheet.dart';

import '../support/fake_actions.dart';

const _name = '[TV] Samsung Q60 Series (55)';
const _ip = '192.168.50.36';
const _q60 = SavedTv(
  ip: _ip,
  name: _name,
  model: 'QA55Q60TAKXXL',
  mac: '02:AB:CD:EF:12:34',
);
const _bedroomSaved = SavedTv(
  ip: '192.168.50.80',
  name: 'Bedroom TV',
  model: 'UA43',
  mac: '00:11:22:33:44:55',
);
const _bedroom = DiscoveredTv(
  '192.168.50.80',
  TvInfo(
    name: 'Bedroom TV',
    model: 'UA43',
    powerOn: true,
    mac: '00:11:22:33:44:55',
  ),
);

Future<FakeActions> _pump(WidgetTester tester, RemoteView view) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final a = FakeActions()
    ..view = view
    ..tv = _q60
    ..knownTvs = [_q60, _bedroomSaved];
  await tester.pumpWidget(
    MaterialApp(
      theme: remoteTheme(),
      home: RemoteScreen(actions: a),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  return a;
}

RemoteView _unreachable({
  bool answers = false,
  Duration? lastSeen,
  bool canWake = true,
  ConnectionCheck? check,
}) => RemoteView(
  state: RemoteState.unreachable,
  name: _name,
  ip: _ip,
  answers: answers,
  lastSeen: lastSeen,
  canWake: canWake,
  check: check,
);

ConnectionCheck _done(CheckOutcome o, {DiscoveredTv? other}) => ConnectionCheck(
  steps: [
    const CheckStep(CheckKind.wifi, CheckStatus.passed),
    const CheckStep(CheckKind.address, CheckStatus.failed, ip: _ip),
    CheckStep(CheckKind.search, CheckStatus.failed, name: other?.info.name),
  ],
  outcome: o,
  other: other,
);

void main() {
  group("can't reach the TV", () {
    testWidgets('says where it looked and when it last connected', (
      tester,
    ) async {
      await _pump(tester, _unreachable(lastSeen: const Duration(minutes: 12)));
      expect(
        find.text("It didn't answer at $_ip. Last connected 12 min ago."),
        findsOneWidget,
      );
    });

    testWidgets('a TV that answers but will not connect says so', (
      tester,
    ) async {
      await _pump(tester, _unreachable(answers: true));
      expect(
        find.text(
          'The TV answers at $_ip, but the remote connection keeps failing.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Check again, Wake TV and Switch TV do what they say', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      await tester.tap(find.text('Check again'));
      expect(a.checks, 1);

      await tester.tap(find.text('Wake TV'));
      await tester.pump();
      expect(a.powers, 1);

      await tester.tap(find.text('Switch TV'));
      await tester.pumpAndSettle();
      expect(find.text('TVs'), findsOneWidget);
    });

    testWidgets('without a MAC there is no Wake TV', (tester) async {
      await _pump(tester, _unreachable(canWake: false));
      expect(find.text('Wake TV'), findsNothing);
      expect(find.text('Switch TV'), findsOneWidget);
    });

    testWidgets('a running check shows each step', (tester) async {
      await _pump(
        tester,
        _unreachable(
          check: const ConnectionCheck(
            steps: [
              CheckStep(CheckKind.wifi, CheckStatus.passed),
              CheckStep(CheckKind.address, CheckStatus.running, ip: _ip),
              CheckStep(CheckKind.search, CheckStatus.waiting),
            ],
          ),
        ),
      );
      expect(find.text('Checking…'), findsWidgets);
      expect(find.text("This phone's Wi-Fi"), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('The TV at $_ip'), findsOneWidget);
      expect(find.text('Asking…'), findsOneWidget);
      expect(find.text('The rest of this Wi-Fi'), findsOneWidget);
      expect(find.text('Check again'), findsNothing);
    });

    testWidgets('nothing found: Wake TV first, then Check again', (
      tester,
    ) async {
      final a = await _pump(
        tester,
        _unreachable(check: _done(CheckOutcome.notFound)),
      );
      expect(find.text("Still can't find the TV"), findsOneWidget);
      Finder inCard(String t) =>
          find.descendant(of: find.byType(StateCard), matching: find.text(t));
      expect(inCard('No answer'), findsOneWidget);
      expect(inCard('Not found'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('card-action')));
      await tester.pump();
      expect(a.powers, 1);
      await tester.tap(find.text('Check again'));
      expect(a.checks, 1);
    });

    testWidgets('another TV answering can be used at once', (tester) async {
      final a = await _pump(
        tester,
        _unreachable(check: _done(CheckOutcome.otherTv, other: _bedroom)),
      );
      expect(find.text("This TV isn't answering"), findsOneWidget);
      expect(find.text('Found Bedroom TV only'), findsOneWidget);
      await tester.tap(find.text('Use Bedroom TV'));
      expect(a.chosen.single.ip, '192.168.50.80');
    });

    testWidgets('a notice shows as a snackbar', (tester) async {
      final a = await _pump(tester, _unreachable());
      a.notice('Found the TV at its new address, 192.168.50.51');
      await tester.pump();
      expect(
        find.text('Found the TV at its new address, 192.168.50.51'),
        findsOneWidget,
      );
    });
  });

  group('TVs sheet', () {
    Future<void> open(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('tv-name')));
      await tester.pumpAndSettle();
    }

    testWidgets('the TV name opens it, and it searches the Wi-Fi', (
      tester,
    ) async {
      final a = await _pump(
        tester,
        const RemoteView(state: RemoteState.on, name: _name),
      );
      await open(tester);

      expect(find.text('TVs'), findsOneWidget);
      expect(find.byType(TvSheet), findsOneWidget);
      expect(find.text('Bedroom TV'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(a.rescans, 1);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(TvSheet), findsNothing);
    });

    testWidgets('a known TV not on this Wi-Fi can still be chosen', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      await open(tester);
      expect(find.text('Not on this Wi-Fi now'), findsOneWidget);
      await tester.tap(find.text('Bedroom TV'));
      await tester.pumpAndSettle();

      expect(a.selected.single.name, 'Bedroom TV');
      expect(find.byType(TvSheet), findsNothing);
    });

    testWidgets('a known TV found on this Wi-Fi is chosen at its address', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      a.discovered = [_bedroom];
      await open(tester);
      expect(find.text('On this Wi-Fi at 192.168.50.80'), findsOneWidget);
      await tester.tap(find.text('Bedroom TV'));
      await tester.pumpAndSettle();

      expect(a.chosen.single.ip, '192.168.50.80');
    });

    testWidgets('a new TV on this Wi-Fi is listed and can be used', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      const lounge = DiscoveredTv(
        '192.168.50.90',
        TvInfo(name: 'Lounge TV', model: 'UA50', powerOn: false, mac: '0A'),
      );
      a.discovered = [lounge];
      await open(tester);
      expect(find.text('In standby at 192.168.50.90'), findsOneWidget);
      await tester.tap(find.text('Lounge TV'));
      await tester.pumpAndSettle();

      expect(a.chosen.single.ip, '192.168.50.90');
    });

    testWidgets('choosing the current TV while unreachable checks it', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      await open(tester);
      await tester.tap(find.text('Not answering at $_ip'));
      await tester.pumpAndSettle();

      expect(a.checks, 1);
    });

    testWidgets('a TV is added by its address, after the address is checked', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      await open(tester);
      await tester.tap(find.text('Add by address'));
      await tester.pumpAndSettle();
      expect(find.text('Add a TV'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('tv-ip')), '192.168.1');
      await tester.tap(find.text('Check and add'));
      await tester.pump();
      expect(find.text('Enter an address like 192.168.1.20'), findsOneWidget);
      expect(a.addedIps, isEmpty);

      a.addByIpResult = false;
      await tester.enterText(
        find.byKey(const ValueKey('tv-ip')),
        '192.168.1.20',
      );
      await tester.tap(find.text('Check and add'));
      await tester.pumpAndSettle();
      expect(
        find.text('No Samsung TV answered at 192.168.1.20'),
        findsOneWidget,
      );

      a.addByIpResult = true;
      await tester.tap(find.text('Check and add'));
      await tester.pumpAndSettle();
      expect(a.addedIps, ['192.168.1.20', '192.168.1.20']);
      expect(find.byType(TvSheet), findsNothing);
    });

    testWidgets('Edit, then Remove, asks first and removes the TV', (
      tester,
    ) async {
      final a = await _pump(tester, _unreachable());
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('tv-edit')));
      await tester.pumpAndSettle();
      expect(find.text('Remove'), findsNWidgets(2));

      await tester.tap(find.text('Bedroom TV'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Bedroom TV?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(a.forgotten, isEmpty);

      await tester.tap(find.text('Bedroom TV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(a.forgotten.single.name, 'Bedroom TV');
      expect(find.text('Bedroom TV'), findsNothing);
      expect(find.byType(TvSheet), findsOneWidget);
    });

    testWidgets('with no TVs at all it says what to do', (tester) async {
      final a = await _pump(
        tester,
        const RemoteView(state: RemoteState.noTv, name: 'No TV yet'),
      );
      a
        ..tv = null
        ..knownTvs = [];
      a.update();
      await open(tester);

      expect(find.textContaining('No TVs yet.'), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-edit')), findsNothing);
    });
  });

  group('no TV chosen yet', () {
    testWidgets('while searching: a looking card, with Add by address', (
      tester,
    ) async {
      final a = await _pump(
        tester,
        const RemoteView(state: RemoteState.start, name: 'No TV yet'),
      );
      a
        ..tv = null
        ..knownTvs = [];
      a.update();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Looking for your TV'), findsOneWidget);
      expect(find.text('Looking for TVs…'), findsOneWidget);
      await tester.tap(find.text('Add by address'));
      // The spinner never settles: pump past the sheet's slide instead.
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Add a TV'), findsOneWidget);
    });

    testWidgets('TVs found: pick one on the card', (tester) async {
      final a = await _pump(
        tester,
        const RemoteView(state: RemoteState.start, name: 'No TV yet'),
      );
      a
        ..tv = null
        ..knownTvs = []
        ..choices = [_bedroom];
      a.update();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Which TV is this remote for?'), findsOneWidget);
      await tester.tap(find.text('Bedroom TV'));
      expect(a.chosen.single.ip, '192.168.50.80');
    });
  });
}
