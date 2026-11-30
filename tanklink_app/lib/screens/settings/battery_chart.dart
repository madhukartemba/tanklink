import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../ble/pump_session.dart';
import '../../ble/tanklink_uuids.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

DateTime _date(int day) => DateTime.utc(1970).add(Duration(days: day));

/// A tank sensor's battery over the pump's daily log: one bar per day from
/// the lowest to the highest reading. Days with no reading are left empty.
class BatteryChart extends StatelessWidget {
  const BatteryChart({super.key, required this.days, this.height = 140});

  /// Oldest first, as the pump sends them.
  final List<BatteryDay> days;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final grid = scheme.outlineVariant.withValues(alpha: 0.6);
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 11);
    final first = days.first.day;
    final span = days.last.day - first + 1;
    final byX = {for (final d in days) d.day - first: d};
    const lowPct = TankLinkUuids.tankBatteryLowPct;

    String? bottomLabel(int x) {
      if (x == 0 || x == span - 1 || (span > 6 && x == (span - 1) ~/ 2)) {
        final d = _date(first + x);
        return '${d.day}/${d.month}';
      }
      return null;
    }

    return Semantics(
      label:
          'Battery each day for the last $span days, from '
          '${days.first.minPct}% to ${days.last.minPct}% at its lowest.',
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, box) {
            final slot = (box.maxWidth - 50) / math.max(1, span);
            final width = (slot * 0.6).clamp(3.0, 16.0);
            return BarChart(
              BarChartData(
                minY: 0,
                maxY: 100,
                alignment: BarChartAlignment.spaceAround,
                barGroups: [
                  for (var x = 0; x < span; x++)
                    BarChartGroupData(
                      x: x,
                      barRods: [
                        if (byX[x] case final d?)
                          BarChartRodData(
                            fromY: d.minPct.toDouble(),
                            // A day with one reading still shows as a dot.
                            toY: math.max(d.maxPct, d.minPct + 2).toDouble(),
                            width: width,
                            color: d.minPct <= lowPct
                                ? scheme.error
                                : scheme.primary,
                            borderRadius: BorderRadius.circular(width / 2),
                          )
                        else
                          BarChartRodData(
                            toY: 0,
                            width: width,
                            color: Colors.transparent,
                          ),
                      ],
                    ),
                ],
                gridData: FlGridData(
                  drawVerticalLine: false,
                  horizontalInterval: 25,
                  getDrawingHorizontalLine: (_) =>
                      FlLine(color: grid, strokeWidth: 1),
                ),
                extraLinesData: ExtraLinesData(
                  horizontalLines: [
                    HorizontalLine(
                      y: lowPct.toDouble(),
                      color: scheme.error.withValues(alpha: 0.6),
                      strokeWidth: 1,
                      dashArray: const [4, 4],
                    ),
                  ],
                ),
                borderData: FlBorderData(
                  show: true,
                  border: Border(bottom: BorderSide(color: grid)),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 14,
                      getTitlesWidget: (_, _) => const SizedBox.shrink(),
                    ),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 36,
                      interval: 50,
                      getTitlesWidget: (v, meta) => SideTitleWidget(
                        meta: meta,
                        child: Text('${v.toInt()}%', style: muted),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (v, meta) {
                        final label = bottomLabel(v.toInt());
                        return label == null
                            ? const SizedBox.shrink()
                            : SideTitleWidget(
                                meta: meta,
                                child: Text(label, style: muted),
                              );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => scheme.inverseSurface,
                    tooltipBorderRadius: BorderRadius.circular(10),
                    tooltipPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItem: (group, _, _, _) {
                      final d = byX[group.x];
                      if (d == null) return null;
                      final date = _date(d.day);
                      return BarTooltipItem(
                        '${_weekdays[date.weekday - 1]} ${date.day} '
                        '${_months[date.month - 1]}\n'
                        '${d.minPct == d.maxPct ? '${d.minPct}%' : '${d.minPct}–${d.maxPct}%'}',
                        TextStyle(
                          color: scheme.onInverseSurface,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      );
                    },
                  ),
                ),
              ),
              duration: const Duration(milliseconds: 250),
            );
          },
        ),
      ),
    );
  }
}
