import 'package:flutter_test/flutter_test.dart';
import 'package:tanklink/ble/battery_trend.dart';
import 'package:tanklink/ble/models.dart';

List<BatteryDay> lows(List<int> pct, {int from = 20000}) => [
  for (var i = 0; i < pct.length; i++)
    BatteryDay(day: from + i, minPct: pct[i], maxPct: 100),
];

void main() {
  test('too few days: unknown', () {
    expect(BatteryOutlook.from(lows([80, 79])).trend, BatteryTrend.unknown);
    expect(BatteryOutlook.from(const []).trend, BatteryTrend.unknown);
  });

  test('flat lows: solar keeping up', () {
    expect(
      BatteryOutlook.from(lows([80, 81, 80, 79, 80])).trend,
      BatteryTrend.steady,
    );
  });

  test('rising lows: charging', () {
    expect(
      BatteryOutlook.from(lows([60, 64, 68, 72])).trend,
      BatteryTrend.charging,
    );
  });

  test('falling lows: days left to empty', () {
    // 2 % a day down to 45 %: (45 - 5) / 2 = 20 days.
    final o = BatteryOutlook.from(lows([53, 51, 49, 47, 45]));
    expect(o.trend, BatteryTrend.draining);
    expect(o.daysLeft, 20);
    expect(o.leftLabel, 'About 3 weeks left');
  });

  test('falling lows, too few days: draining with no estimate', () {
    final o = BatteryOutlook.from(lows([60, 52, 45]));
    expect(o.trend, BatteryTrend.draining);
    expect(o.daysLeft, isNull);
  });

  test('settling after a full charge is left out', () {
    // 100 → 92 is the voltage settling, not the drain: the drain after it
    // is 1 % a day.
    final o = BatteryOutlook.from(lows([100, 96, 92, 85, 84, 83, 82, 81]));
    expect(o.trend, BatteryTrend.draining);
    expect(o.daysLeft, 76);
  });

  test('only the drain since the last full day counts', () {
    final o = BatteryOutlook.from(lows([40, 30, 20, 95, 89, 88, 87]));
    expect(o.trend, BatteryTrend.draining);
    expect(o.daysLeft, isNull);
  });

  test('full now: steady', () {
    expect(BatteryOutlook.from(lows([70, 80, 95])).trend, BatteryTrend.steady);
    expect(BatteryOutlook.from(lows([95])).trend, BatteryTrend.unknown);
  });

  test('one cloudy day does not set the trend', () {
    // Steady at 80 apart from one 60 % day.
    expect(
      BatteryOutlook.from(lows([80, 80, 60, 80, 79, 80])).trend,
      BatteryTrend.steady,
    );
  });

  test('labels', () {
    expect(
      const BatteryOutlook(BatteryTrend.draining, daysLeft: 5).leftLabel,
      'About 5 days left',
    );
    expect(
      const BatteryOutlook(BatteryTrend.draining, daysLeft: 90).leftLabel,
      'Months left',
    );
    expect(const BatteryOutlook(BatteryTrend.steady).leftLabel, isNull);
  });

  group('charging right now', () {
    // Lows falling to 9 % today; today it has charged up to 22 %.
    final days = [
      ...lows([30, 24, 18, 13]),
      const BatteryDay(day: 20004, minPct: 9, maxPct: 22),
    ];

    test('reading well above today\'s low: charging', () {
      expect(BatteryOutlook.from(days).trend, BatteryTrend.draining);
      final o = BatteryOutlook.from(days, nowPct: 22, today: 20004);
      expect(o.trend, BatteryTrend.charging);
      expect(o.daysLeft, isNull);
    });

    test('falling back from today\'s high: the trend again', () {
      expect(
        BatteryOutlook.from(days, nowPct: 19, today: 20004).trend,
        BatteryTrend.draining,
      );
    });

    test('small rise: the trend', () {
      final flat = [
        ...lows([30, 24, 18, 13]),
        const BatteryDay(day: 20004, minPct: 9, maxPct: 12),
      ];
      expect(
        BatteryOutlook.from(flat, nowPct: 12, today: 20004).trend,
        BatteryTrend.draining,
      );
    });

    test('log not from today: the trend', () {
      expect(
        BatteryOutlook.from(days, nowPct: 22, today: 20005).trend,
        BatteryTrend.draining,
      );
    });
  });
}
