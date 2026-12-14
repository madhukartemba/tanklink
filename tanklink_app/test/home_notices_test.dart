// The home screen's notices: as many cards as fit, the rest in one row that
// opens them all in a sheet.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tanklink/screens/home/home_notices.dart';
import 'package:tanklink/util/haptics.dart';

HomeNotice _notice(String title, int priority) => HomeNotice(
  id: title,
  priority: priority,
  tone: NoticeTone.error,
  icon: Icons.error_outline_rounded,
  title: title,
  detail: '$title in full',
);

Future<void> _show(
  WidgetTester t,
  List<HomeNotice> notices, {
  required double maxHeight,
}) => t.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: HomeNoticeList(source: (_) => notices),
        ),
      ),
    ),
  ),
);

void main() {
  setUp(() => Haptics.enabled = false);

  final three = [
    _notice('Gamma', 30),
    _notice('Alpha', 10),
    _notice('Beta', 20),
  ];

  testWidgets('two cards, then the rest in one row', (t) async {
    await _show(t, three, maxHeight: 1000);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsNothing);
    expect(find.text('1 more · Gamma'), findsOneWidget);
  });

  testWidgets('only the row when no card fits', (t) async {
    await _show(t, three, maxHeight: 60);
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('3 notices · Alpha, Beta, Gamma'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('one notice that does not fit is its own row', (t) async {
    await _show(t, [_notice('Alpha', 10)], maxHeight: 60);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Alpha in full'), findsNothing);
  });

  testWidgets('the row opens every notice in full', (t) async {
    await _show(t, three, maxHeight: 60);
    await t.tap(find.textContaining('3 notices ·'));
    await t.pumpAndSettle();
    expect(find.text('3 notices'), findsOneWidget);
    for (final n in three) {
      expect(find.text('${n.title} in full'), findsOneWidget);
    }
  });

  testWidgets('a card opens just that notice', (t) async {
    await _show(t, three, maxHeight: 1000);
    await t.tap(find.text('Beta'));
    await t.pumpAndSettle();
    // Beta is on its card and in the sheet; Alpha only on its card.
    expect(find.text('Beta in full'), findsNWidgets(2));
    expect(find.text('Alpha in full'), findsOneWidget);
    expect(find.text('3 notices'), findsNothing);
  });
}
