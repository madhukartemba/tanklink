// The ⓘ help sheet and the wiring guide: they open, show their text, and the
// guide only offers the Starter screen where it isn't already underneath.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tanklink/ble/pump_session.dart';
import 'package:tanklink/ble/tanklink_uuids.dart';
import 'package:tanklink/help/help_button.dart';
import 'package:tanklink/help/help_topics.dart';
import 'package:tanklink/screens/wiring/pump_terminals_picture.dart';
import 'package:tanklink/screens/wiring/wiring_guide_screen.dart';

Widget _app(PumpSession session, Widget home) =>
    ChangeNotifierProvider<PumpSession>.value(
      value: session,
      child: MaterialApp(home: home),
    );

void main() {
  testWidgets('ⓘ opens its topic and Got it closes it', (t) async {
    await t.pumpWidget(
      _app(
        PumpSession(),
        const Scaffold(body: Center(child: HelpButton(Help.autoOff))),
      ),
    );
    await t.tap(find.byTooltip('About auto-off'));
    await t.pumpAndSettle();
    expect(find.text('Auto-off'), findsOneWidget);
    expect(find.text(Help.autoOff.lines.first), findsOneWidget);

    await t.tap(find.text('Got it'));
    await t.pumpAndSettle();
    expect(find.text('Auto-off'), findsNothing);
  });

  testWidgets('guide lists both panels and opens a panel page', (t) async {
    await t.pumpWidget(_app(PumpSession(), const WiringGuideScreen()));
    expect(find.text('Starter with Start and Stop buttons'), findsOneWidget);
    expect(find.text('MCB only, no starter'), findsOneWidget);
    // Not connected: nothing claims what this pump is set to.
    expect(find.textContaining('This pump is set to'), findsNothing);

    await t.tap(find.text('Starter with Start and Stop buttons'));
    await t.pumpAndSettle();
    expect(find.text('Starter setting: Two-button starter'), findsOneWidget);
    // Offline: no way to change the setting from here.
    expect(find.text('Set it'), findsNothing);
    // The unit first, then the circuit at the starter.
    expect(find.text('On the TankLink unit'), findsOneWidget);
    expect(find.byType(PumpTerminalsPicture), findsOneWidget);
    await t.scrollUntilVisible(find.text('Relay 2'), 300);
    expect(find.text('At the starter'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Steps'), 300);
    await t.scrollUntilVisible(find.text('Common mistakes'), 300);
  });

  testWidgets('panel page shows the setting and offers to change it', (
    t,
  ) async {
    final session = PumpSession()
      ..connected = true
      ..authed = true
      ..settingsLoaded = true
      ..starterType = TankLinkUuids.starterNone;
    await t.pumpWidget(_app(session, const SizedBox()));
    final context = t.element(find.byType(SizedBox));
    openWiringGuide(context, starterType: TankLinkUuids.starterSinglePhase);
    await t.pumpAndSettle();
    expect(find.text('MCB only, no starter'), findsOneWidget);
    expect(find.text('Set it'), findsOneWidget);

    // Set already: says so, and no button.
    session.starterType = TankLinkUuids.starterSinglePhase;
    session.notifyListeners();
    await t.pump();
    expect(
      find.text('This pump is set to Single-phase MCB starter'),
      findsOneWidget,
    );
    expect(find.text('Set it'), findsNothing);
  });

  testWidgets('opened from the Starter screen: no link back to it', (t) async {
    final session = PumpSession()
      ..connected = true
      ..authed = true
      ..settingsLoaded = true;
    await t.pumpWidget(_app(session, const SizedBox()));
    final context = t.element(find.byType(SizedBox));
    openWiringGuide(
      context,
      starterType: TankLinkUuids.starterTwoButton,
      fromStarter: true,
    );
    await t.pumpAndSettle();
    expect(find.text('Set it'), findsNothing);
  });
}
