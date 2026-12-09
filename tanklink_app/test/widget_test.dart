// The whole app starts up. Its first frame is StartGate's blank page: the
// welcome pages or home only appear once the stores have answered.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tanklink/main.dart';
import 'package:tanklink/util/app_prefs.dart';

Future<void> _startApp(WidgetTester t, Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({}); // no saved pumps
  final appPrefs = await AppPrefs.load();
  await t.pumpWidget(TankLinkApp(prefs: appPrefs));
  expect(find.text('TankLink'), findsNothing); // still deciding
  await t.pump();
}

void main() {
  testWidgets('first launch opens on the welcome pages', (t) async {
    await _startApp(t, {});
    expect(find.text('Welcome to TankLink'), findsOneWidget);
  });

  testWidgets('after the welcome, the app opens on home', (t) async {
    await _startApp(t, {'welcome_seen': true});
    expect(find.text('TankLink'), findsOneWidget);
  });

  testWidgets('the welcome pages show the wiring guide', (t) async {
    await _startApp(t, {});
    for (var i = 0; i < 3; i++) {
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
    }
    expect(find.text('Connect it to your motor'), findsOneWidget);
    await t.tap(find.text('Open the wiring guide'));
    await t.pumpAndSettle();
    expect(find.text('Which panel do you have?'), findsOneWidget);
  });
}
