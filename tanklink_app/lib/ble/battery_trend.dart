/// Battery trend of a solar tank sensor, from the pump's daily battery log.
///
/// Pure, so it is unit tested. The daily **low** is used: on solar it is the
/// reading before the panel starts charging again, so a falling low means
/// the panel is not keeping up.
///
/// The tank reports charge left (its voltage curve is a LiPo's), so the low
/// falls by about the same percentage each day under a steady drain, whatever
/// the pack's size. "Days left" is that daily drop measured from the log; no
/// capacity or current is assumed.
library;

import 'models.dart';

enum BatteryTrend {
  /// Not enough days logged yet.
  unknown,

  /// The daily low is rising: solar charges more than the sensor uses.
  charging,

  /// The daily low holds: solar keeps up.
  steady,

  /// The daily low is falling: see [BatteryOutlook.daysLeft].
  draining,
}

class BatteryOutlook {
  const BatteryOutlook(this.trend, {this.daysLeft});

  final BatteryTrend trend;

  /// Days until the daily low reaches [BatteryOutlook.emptyPct], when draining
  /// and there are enough days of the current drain to say.
  final int? daysLeft;

  /// Below this the sensor stops sending reliably.
  static const emptyPct = 5;

  /// A daily low at or above this counts as full. Right after a full charge
  /// the voltage settles for a day or two, which looks like a fast drain, so
  /// these days are left out of the slope.
  static const fullPct = 90;

  /// Days of log needed before guessing a trend.
  static const minDays = 3;

  /// Days of the current drain needed before saying how many days are left.
  static const minDaysForEstimate = 5;

  /// Slope (percent per day) that counts as flat.
  static const flatPerDay = 0.5;

  /// "About 3 weeks left", or null when there is no estimate.
  String? get leftLabel {
    final d = daysLeft;
    if (d == null) return null;
    if (d <= 1) return 'About a day left';
    if (d < 14) return 'About $d days left';
    if (d < 60) return 'About ${(d / 7).round()} weeks left';
    return 'Months left';
  }

  /// Points above today's low, and at most this far below today's high,
  /// for the latest reading to count as charging now.
  static const chargingNowRise = 5;
  static const chargingNowFromHigh = 2;

  /// [nowPct] is the latest reading and [today] the pump-local day it is
  /// from. The daily-low trend only moves a day later, so a battery that is
  /// filling up in the sun right now shows as charging, whatever the lows say.
  static BatteryOutlook from(List<BatteryDay> days, {int? nowPct, int? today}) {
    if (days.isEmpty) return const BatteryOutlook(BatteryTrend.unknown);
    final last = days.last;
    if (nowPct != null &&
        last.day == today &&
        nowPct >= last.minPct + chargingNowRise &&
        nowPct >= last.maxPct - chargingNowFromHigh) {
      return const BatteryOutlook(BatteryTrend.charging);
    }
    // Full now: solar has caught up, whatever came before.
    if (days.last.minPct >= fullPct) {
      return days.length < minDays
          ? const BatteryOutlook(BatteryTrend.unknown)
          : const BatteryOutlook(BatteryTrend.steady);
    }
    // The current stretch below full: the days since the low was last full.
    var first = days.length - 1;
    while (first > 0 && days[first - 1].minPct < fullPct) {
      first--;
    }
    final run = days.sublist(first);
    final span = run.last.day - run.first.day;
    if (run.length < minDays || span < minDays - 1) {
      return const BatteryOutlook(BatteryTrend.unknown);
    }
    final slope = _medianSlope(run);
    if (slope > flatPerDay) return const BatteryOutlook(BatteryTrend.charging);
    if (slope >= -flatPerDay) return const BatteryOutlook(BatteryTrend.steady);
    if (run.length < minDaysForEstimate || span < minDaysForEstimate - 1) {
      return const BatteryOutlook(BatteryTrend.draining);
    }
    final left = (run.last.minPct - emptyPct) / -slope;
    return BatteryOutlook(
      BatteryTrend.draining,
      daysLeft: left < 0 ? 0 : left.round(),
    );
  }

  /// Median of the slopes between every pair of days (Theil–Sen), so one
  /// cloudy day or odd reading doesn't set the trend.
  static double _medianSlope(List<BatteryDay> days) {
    final slopes = <double>[
      for (var i = 0; i < days.length; i++)
        for (var j = i + 1; j < days.length; j++)
          if (days[j].day != days[i].day)
            (days[j].minPct - days[i].minPct) / (days[j].day - days[i].day),
    ]..sort();
    final m = slopes.length ~/ 2;
    return slopes.length.isOdd ? slopes[m] : (slopes[m - 1] + slopes[m]) / 2;
  }
}
