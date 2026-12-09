import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ble/tanklink_uuids.dart';

/// The pump unit as printed (`3D Print/PumpNode`), and a close-up of the six
/// relay screws in its front slot. The screws for [starterType] are lit, with
/// a wire to where each goes; null shows them all, unlit.
///
/// Sizes come from the enclosure: a 96 × 54 × 25 mm box, the TankLink plate
/// over the screws at the front right of the lid, the wire slot below it.
class PumpTerminalsPicture extends StatelessWidget {
  const PumpTerminalsPicture({super.key, this.starterType});

  final int? starterType;

  /// The screws in the front slot, left to right, looking at the front of the
  /// unit. Relay 1 is on the left (the relay module as fitted).
  static const screws = ['NO', 'COM', 'NC', 'NO', 'COM', 'NC'];

  List<_Dest> get _dests => switch (starterType) {
    TankLinkUuids.starterTwoButton => const [
      _Dest('Start button', 0, 2.1, [0, 1]),
      _Dest('Stop button, in line', 3.5, 6, [4, 5]),
    ],
    // COM's box sits next to NO's wire; NO's wire runs past it to the
    // coil's box below.
    TankLinkUuids.starterSinglePhase => const [
      _Dest('Live, after the MCB', 1.1, 4.4, [1]),
      _Dest('Contactor coil A1', 0, 4.4, [0], row: 1),
    ],
    _ => const [],
  };

  String get _semantics => switch (starterType) {
    TankLinkUuids.starterTwoButton =>
      'Picture of the TankLink unit. Lift the TankLink plate at the front '
          'right of the lid to reach six screws. Left to right: relay 1 NO, '
          'COM, NC, then relay 2 NO, COM, NC. Relay 1 NO and COM go to the '
          'Start button. Relay 2 COM and NC go in line with the Stop button. '
          'Relay 1 NC and relay 2 NO stay empty.',
    TankLinkUuids.starterSinglePhase =>
      'Picture of the TankLink unit. Lift the TankLink plate at the front '
          'right of the lid to reach six screws. Left to right: relay 1 NO, '
          'COM, NC, then relay 2 NO, COM, NC. Relay 1 NO goes to the '
          'contactor coil A1, relay 1 COM to live after the MCB. The other '
          'four stay empty.',
    _ =>
      'Picture of the TankLink unit. Lift the TankLink plate at the front '
          'right of the lid to reach six screws. Left to right: relay 1 NO, '
          'COM, NC, then relay 2 NO, COM, NC.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final styles = _Styles(theme.textTheme.bodyMedium!);
    // The close-up has six columns: past 1.2x the labels would collide. The
    // whole picture is described in [_semantics].
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2);
    final dests = _dests;
    return Semantics(
      label: _semantics,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, c) {
                  final layout = _Layout(c.maxWidth, styles, scaler, dests);
                  return CustomPaint(
                    size: Size(c.maxWidth, layout.height),
                    painter: _Painter(layout, styles, scheme, scaler, dests),
                  );
                },
              ),
              const SizedBox(height: 10),
              Text(
                dests.isEmpty
                    ? 'Wires go in through the slot in front. Each relay’s '
                          'middle screw is COM.'
                    : 'Wires go in through the slot in front. Grey screws '
                          'stay empty.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where some screws' wires go. [from] and [to] are in screw columns (0-6);
/// a box in [row] 1 sits below row 0, its wires running past row 0's boxes.
class _Dest {
  const _Dest(this.label, this.from, this.to, this.screws, {this.row = 0});

  final String label;
  final double from;
  final double to;
  final List<int> screws;
  final int row;
}

/// The picture's text, in the app's font.
class _Styles {
  _Styles(TextStyle base)
    : label = base.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        height: 1.2,
        letterSpacing: 0,
      ),
      dest = base.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        height: 1.2,
        letterSpacing: 0,
      );

  final TextStyle label;
  final TextStyle dest;
}

TextPainter _text(
  String s,
  TextStyle style,
  TextScaler scaler, {
  double maxWidth = double.infinity,
  TextAlign align = TextAlign.left,
}) => TextPainter(
  text: TextSpan(text: s, style: style),
  textDirection: TextDirection.ltr,
  textAlign: align,
  textScaler: scaler,
)..layout(maxWidth: maxWidth);

/// Where everything goes for a given width. Millimetres are the enclosure's;
/// [p] maps a point on the box (x from its left end, depth from its front,
/// z up from the bottom) to the canvas, in an oblique view.
class _Layout {
  _Layout(this.width, _Styles styles, TextScaler scaler, List<_Dest> dests) {
    final lift = _text('Lift the TankLink plate', styles.label, scaler);
    liftHeight = lift.height;
    k = (width - 8) / (_boxW + _boxD * _dx);
    sketchTop = liftHeight + 10;
    frontTop = sketchTop + _boxD * _dy * k;
    sketchBottom = frontTop + _boxH * k;

    pitch = (width - 2 * _margin) / 6;
    groupTop = sketchBottom + 22;
    final group = _text('Relay 1', styles.label, scaler);
    blockTop = groupTop + group.height + 4;
    final term = _text('COM', styles.label, scaler);
    screwR = math.min(pitch * 0.28, 13.0);
    termLabelTop = blockTop + 6;
    screwY = termLabelTop + term.height + 6 + screwR;
    blockBottom = screwY + screwR + 8;
    final rows = dests.isEmpty
        ? 0
        : dests.map((d) => d.row).reduce(math.max) + 1;
    final rowH = List.filled(rows, 0.0);
    for (final d in dests) {
      final t = _text(
        d.label,
        styles.dest,
        scaler,
        maxWidth: (d.to - d.from) * pitch - 14,
        align: TextAlign.center,
      );
      rowH[d.row] = math.max(rowH[d.row], t.height + 14);
    }
    var y = blockBottom + 26;
    for (var r = 0; r < rows; r++) {
      rowTop.add(y);
      this.rowH.add(rowH[r]);
      y += rowH[r] + 16;
    }
    height = rows == 0 ? blockBottom + 2 : y - 16 + 2;
  }

  static const _boxW = 96.0, _boxD = 54.0, _boxH = 25.0;
  static const _margin = 6.0;
  static final _dx = 0.5 * math.cos(math.pi * 35 / 180);
  static final _dy = 0.5 * math.sin(math.pi * 35 / 180);

  final double width;
  late final double liftHeight;
  late final double k;
  late final double sketchTop;
  late final double frontTop;
  late final double sketchBottom;
  late final double pitch;
  late final double groupTop;
  late final double blockTop;
  late final double termLabelTop;
  late final double screwR;
  late final double screwY;
  late final double blockBottom;
  final rowTop = <double>[];
  final rowH = <double>[];
  late final double height;

  Offset p(double x, double depth, double z) => Offset(
    4 + (x + depth * _dx) * k,
    frontTop + (_boxH - z - depth * _dy) * k,
  );

  double screwX(int i) => _margin + pitch * (i + 0.5);

  double colX(double col) => _margin + pitch * col;
}

const _black = Color(0xFF000000);

class _Painter extends CustomPainter {
  _Painter(this.l, this.styles, this.scheme, this.scaler, this.dests);

  final _Layout l;
  final _Styles styles;
  final ColorScheme scheme;
  final TextScaler scaler;
  final List<_Dest> dests;

  Set<int> get _used => {for (final d in dests) ...d.screws};

  Path _poly(List<Offset> pts) => Path()..addPolygon(pts, true);

  Paint _fill(Color c) => Paint()..color = c;

  Paint _stroke(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

  /// A rectangle on the front face, [x0]-[x1] by [z0]-[z1] mm.
  Path _frontRect(double x0, double x1, double z0, double z1) {
    final a = l.p(x0, 0, z1), b = l.p(x1, 0, z0);
    return Path()..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromPoints(a, b),
        Radius.circular((z1 - z0) * l.k / 2),
      ),
    );
  }

  void _sketch(Canvas canvas) {
    final p = l.p;
    final edge = _stroke(scheme.outline, 1.4);
    final front = scheme.surfaceContainerHighest;
    final top = Color.lerp(front, scheme.surface, 0.45)!;
    final side = Color.lerp(front, scheme.onSurface, 0.10)!;
    // Holes are darker than the case in both themes.
    final opening = Color.lerp(front, _black, 0.45)!;

    final topFace = _poly([
      p(0, 0, 25),
      p(96, 0, 25),
      p(96, 54, 25),
      p(0, 54, 25),
    ]);
    final sideFace = _poly([
      p(96, 0, 0),
      p(96, 54, 0),
      p(96, 54, 25),
      p(96, 0, 25),
    ]);
    final frontFace = _poly([
      p(0, 0, 0),
      p(96, 0, 0),
      p(96, 0, 25),
      p(0, 0, 25),
    ]);
    canvas
      ..drawPath(topFace, _fill(top))
      ..drawPath(sideFace, _fill(side))
      ..drawPath(frontFace, _fill(front));

    // Where the lid meets the box.
    final seam = _stroke(scheme.outlineVariant, 1);
    canvas
      ..drawLine(p(0, 0, 16), p(96, 0, 16), seam)
      ..drawLine(p(96, 0, 16), p(96, 54, 16), seam);

    // MT logo at the front left of the lid.
    canvas.drawPath(
      _poly([
        p(2.4, 2.4, 25),
        p(13.4, 2.4, 25),
        p(13.4, 13.4, 25),
        p(2.4, 13.4, 25),
      ]),
      _stroke(scheme.outlineVariant, 1),
    );

    // USB-C at the front left, the cable hole in the right end.
    canvas.drawPath(_frontRect(8.4, 17.6, 7.8, 11.2), _fill(opening));
    final hole = Path();
    for (var i = 0; i <= 24; i++) {
      final t = i / 24 * 2 * math.pi;
      final pt = p(96, 17.5 + 3.25 * math.cos(t), 12 + 3.25 * math.sin(t));
      i == 0 ? hole.moveTo(pt.dx, pt.dy) : hole.lineTo(pt.dx, pt.dy);
    }
    canvas.drawPath(hole, _fill(opening));

    canvas
      ..drawPath(topFace, edge)
      ..drawPath(sideFace, edge)
      ..drawPath(frontFace, edge);

    // The TankLink plate over the screws, and the wire slot below it.
    final plate = _poly([
      p(57.4, 3.4, 25),
      p(92.6, 3.4, 25),
      p(92.6, 12.6, 25),
      p(57.4, 12.6, 25),
    ]);
    canvas
      ..drawPath(plate, _fill(scheme.primaryContainer))
      ..drawPath(plate, _stroke(scheme.primary, 2));
    final slot = _frontRect(58.4, 90.4, 6, 11);
    canvas
      ..drawPath(slot, _fill(Color.lerp(front, _black, 0.7)!))
      ..drawPath(slot, _stroke(scheme.primary, 2));

    // "Lift the TankLink plate", top right, pointing at the plate.
    final lift = _text(
      'Lift the TankLink plate',
      styles.label.copyWith(color: scheme.primary),
      scaler,
    );
    final lx = l.width - lift.width - 2;
    lift.paint(canvas, Offset(lx, 0));
    final plateMid = p(75, 8, 25);
    final from = Offset(
      (lx + lift.width / 2).clamp(plateMid.dx - 40, plateMid.dx + 40),
      l.liftHeight + 2,
    );
    final arrow = _stroke(scheme.primary, 1.6);
    canvas.drawLine(from, plateMid, arrow);
    canvas.drawCircle(plateMid, 2.5, _fill(scheme.primary));
  }

  void _zoomLines(Canvas canvas) {
    final line = _stroke(scheme.outline.withValues(alpha: 0.6), 1);
    final left = l.p(58.4, 0, 6), right = l.p(90.4, 0, 6);
    canvas
      ..drawLine(left, Offset(l.colX(0) + 2, l.blockTop), line)
      ..drawLine(right, Offset(l.colX(6) - 2, l.blockTop), line);
  }

  void _strip(Canvas canvas) {
    final used = _used;
    final anyUsed = used.isNotEmpty;

    for (final (i, name) in [(0, 'Relay 1'), (1, 'Relay 2')]) {
      final t = _text(
        name,
        styles.label.copyWith(color: scheme.onSurface),
        scaler,
      );
      t.paint(canvas, Offset(l.colX(i * 3 + 1.5) - t.width / 2, l.groupTop));
      final block = RRect.fromRectAndRadius(
        Rect.fromLTRB(
          l.colX(i * 3.0) + 2,
          l.blockTop,
          l.colX(i * 3.0 + 3) - 2,
          l.blockBottom,
        ),
        const Radius.circular(8),
      );
      canvas
        ..drawRRect(block, _fill(scheme.secondaryContainer))
        ..drawRRect(block, _stroke(scheme.outline, 1.2));
    }

    for (var i = 0; i < 6; i++) {
      final on = used.contains(i);
      final dim = anyUsed && !on;
      final x = l.screwX(i);
      final label = _text(
        PumpTerminalsPicture.screws[i],
        styles.label.copyWith(
          color: on
              ? scheme.primary
              : scheme.onSecondaryContainer.withValues(alpha: dim ? 0.4 : 1),
        ),
        scaler,
      );
      label.paint(canvas, Offset(x - label.width / 2, l.termLabelTop));

      final c = Offset(x, l.screwY);
      final metal = Color.lerp(scheme.surface, scheme.outline, 0.35)!;
      canvas
        ..drawCircle(
          c,
          l.screwR,
          _fill(dim ? metal.withValues(alpha: 0.5) : metal),
        )
        ..drawCircle(
          c,
          l.screwR,
          on
              ? _stroke(scheme.primary, 3)
              : _stroke(scheme.outline.withValues(alpha: dim ? 0.4 : 1), 1.2),
        );
      final d = Offset(l.screwR * 0.55, -l.screwR * 0.55);
      canvas.drawLine(
        c - d,
        c + d,
        _stroke(scheme.onSurfaceVariant.withValues(alpha: dim ? 0.35 : 0.9), 2),
      );
    }
  }

  void _dests(Canvas canvas) {
    final wire = _stroke(scheme.primary, 3.5);
    for (final d in dests) {
      final top = l.rowTop[d.row], h = l.rowH[d.row];
      for (final s in d.screws) {
        final x = l.screwX(s);
        canvas.drawLine(Offset(x, l.screwY + l.screwR), Offset(x, top), wire);
      }
      final box = RRect.fromRectAndRadius(
        Rect.fromLTRB(l.colX(d.from) + 1, top, l.colX(d.to) - 1, top + h),
        const Radius.circular(10),
      );
      canvas
        ..drawRRect(box, _fill(scheme.surfaceContainerHighest))
        ..drawRRect(box, _stroke(scheme.outlineVariant, 1));
      final t = _text(
        d.label,
        styles.dest.copyWith(color: scheme.onSurface),
        scaler,
        maxWidth: box.width - 14,
        align: TextAlign.center,
      );
      t.paint(
        canvas,
        Offset(
          box.left + (box.width - t.width) / 2,
          box.top + (h - t.height) / 2,
        ),
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    _sketch(canvas);
    _zoomLines(canvas);
    _strip(canvas);
    _dests(canvas);
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.l.width != l.width ||
      old.scheme != scheme ||
      old.styles.label != styles.label ||
      old.scaler != scaler ||
      old.dests != dests;
}
