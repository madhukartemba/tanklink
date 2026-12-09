// The set-up steps after adding a pump: what is done shows as done, and each
// step opens its screen and comes back.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tanklink/ble/pump_session.dart';
import 'package:tanklink/ble/tanklink_uuids.dart';
import 'package:tanklink/screens/setup_screen.dart';

void main() {
  testWidgets('starter set, no tank yet: one of two done', (t) async {
    final session = PumpSession()
      ..authed = true
      ..connected = true
      ..settingsLoaded = true
      ..starterType = TankLinkUuids.starterTwoButton;
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      ChangeNotifierProvider<PumpSession>.value(
        value: session,
        child: MaterialApp(
          navigatorKey: nav,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openSetup(context),
                child: const Text('HOME'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('HOME'));
    await t.pumpAndSettle();

    // No Wi-Fi status read and no alerts on this test phone: two steps.
    expect(find.textContaining('1 of 2 done'), findsOneWidget);
    expect(find.text('Connect the motor'), findsOneWidget);
    expect(find.textContaining('Starter: '), findsOneWidget);

    // The tank step opens the pairing prompt; Skip comes back here.
    await t.tap(find.text('Pair a tank sensor'));
    await t.pumpAndSettle();
    expect(find.text('Pair a tank sensor?'), findsOneWidget);
    await t.tap(find.text('Skip for now'));
    await t.pumpAndSettle();
    expect(find.text('Connect the motor'), findsOneWidget);

    // The motor step opens the wiring guide on this pump's panel.
    await t.tap(find.text('Connect the motor'));
    await t.pumpAndSettle();
    expect(find.text('On the TankLink unit'), findsOneWidget);
    nav.currentState!.pop();
    await t.pumpAndSettle();

    await t.tap(find.text('Finish later'));
    await t.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    expect(nav.currentState!.canPop(), isFalse);
  });
}
