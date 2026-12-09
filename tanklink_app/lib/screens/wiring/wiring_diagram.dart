import 'package:material_ui/material_ui.dart';

/// Simple top-to-bottom wiring pictures for the wiring guide. They show how
/// the parts connect, not where the screws are. TankLink's relays are drawn
/// filled; the wires an installer adds are drawn thick and coloured.

enum _Wire { existing, added }

enum _Part { panel, tanklink }

/// Two-button starter: relay 2 (COM–NC) in line with the Stop button, relay 1
/// (COM–NO) across the Start button. Matches `relay_control.c`.
class TwoButtonDiagram extends StatelessWidget {
  const TwoButtonDiagram({super.key});

  @override
  Widget build(BuildContext context) {
    return const _Diagram(
      semantics:
          'Wiring picture. From the starter\'s supply, through the Stop '
          'button, then through relay 2 from COM to NC. Then three paths side '
          'by side: the Start button, relay 1 from COM to NO, and the '
          'starter\'s hold contact. They join and go to the contactor coil.',
      children: [
        _End('From the starter’s supply'),
        _WireLine(_Wire.existing),
        _Box('Stop button', _Part.panel),
        _WireLine(_Wire.added),
        _Box('Relay 2', _Part.tanklink, inTag: 'COM', outTag: 'NC'),
        _WireLine(_Wire.added),
        _Branches(
          topBus: _Wire.existing,
          bottomBus: _Wire.existing,
          branches: [
            _Branch(_Box('Start button', _Part.panel), _Wire.existing),
            _Branch(
              _Box('Relay 1', _Part.tanklink, inTag: 'COM', outTag: 'NO'),
              _Wire.added,
            ),
            _Branch(_Box('Hold contact', _Part.panel), _Wire.existing),
          ],
        ),
        _WireLine(_Wire.existing),
        _Box('Contactor coil', _Part.panel),
        _WireLine(_Wire.existing),
        _End('Back to the supply'),
      ],
    );
  }
}

/// Single-phase MCB: relay 1 (COM–NO) switches a contactor's coil; the
/// contactor carries the motor. Matches `relay_control.c`.
class SinglePhaseDiagram extends StatelessWidget {
  const SinglePhaseDiagram({super.key});

  @override
  Widget build(BuildContext context) {
    return const _Diagram(
      semantics:
          'Wiring picture. Live from the supply goes through the MCB, then '
          'splits. One path goes through relay 1 from COM to NO, then the '
          'contactor coil, then neutral. The other goes through the '
          'contactor\'s main contacts to the motor.',
      children: [
        _End('Live from the supply'),
        _WireLine(_Wire.existing),
        _Box('MCB', _Part.panel),
        _WireLine(_Wire.added),
        _Branches(
          topBus: _Wire.added,
          branches: [
            _Branch(
              Column(
                children: [
                  _Box('Relay 1', _Part.tanklink, inTag: 'COM', outTag: 'NO'),
                  _WireLine(_Wire.added),
                  _Box('Contactor coil\nA1 – A2', _Part.panel),
                  _WireLine(_Wire.added),
                  _End('Neutral'),
                ],
              ),
              _Wire.added,
            ),
            _Branch(
              Column(
                children: [
                  _Box('Contactor main contacts', _Part.panel),
                  _WireLine(_Wire.added),
                  _Box('Motor', _Part.panel),
                  _WireLine(_Wire.existing),
                  _End('Neutral'),
                ],
              ),
              _Wire.added,
            ),
          ],
        ),
        SizedBox(height: 10),
        _Caption(
          'The coil and the main contacts are one contactor. While relay 1 '
          'powers the coil, the contacts close and the motor runs.',
        ),
      ],
    );
  }
}

class _Diagram extends StatelessWidget {
  const _Diagram({required this.semantics, required this.children});

  final String semantics;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Three paths side by side leave little room: past 1.2x the labels
    // would break mid-word. The full description is in [semantics].
    return Semantics(
      label: semantics,
      child: ExcludeSemantics(
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...children,
                const SizedBox(height: 14),
                const _Legend(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color _wireColor(ColorScheme scheme, _Wire w) =>
    w == _Wire.added ? scheme.primary : scheme.outline;

double _wireWidth(_Wire w) => w == _Wire.added ? 3.5 : 2;

class _WireLine extends StatelessWidget {
  const _WireLine(this.kind, {this.height = 18});

  /// Fills the height it is given.
  const _WireLine.fill(this.kind) : height = double.infinity;

  final _Wire kind;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SizedBox(
        width: _wireWidth(kind),
        height: height,
        child: ColoredBox(
          color: _wireColor(Theme.of(context).colorScheme, kind),
        ),
      ),
    );
  }
}

class _End extends StatelessWidget {
  const _End(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 12,
        fontStyle: FontStyle.italic,
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 12,
        height: 1.35,
      ),
    );
  }
}

/// A part. A TankLink relay shows the terminal the wire comes in on and the
/// one it leaves from.
class _Box extends StatelessWidget {
  const _Box(this.label, this.kind, {this.inTag, this.outTag});

  final String label;
  final _Part kind;
  final String? inTag;
  final String? outTag;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ours = kind == _Part.tanklink;
    final box = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: ours ? scheme.primaryContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: ours ? scheme.primary : scheme.outlineVariant,
          width: ours ? 2 : 1,
        ),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: ours ? scheme.onPrimaryContainer : scheme.onSurface,
          fontSize: 13,
          fontWeight: ours ? FontWeight.w700 : FontWeight.w500,
          height: 1.25,
        ),
      ),
    );
    if (inTag == null && outTag == null) return Center(child: box);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (inTag != null) _Tag(inTag!),
        box,
        if (outTag != null) _Tag(outTag!),
      ],
    );
  }
}

/// A relay terminal name, sitting on the wire.
class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: scheme.onPrimary,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _Branch {
  const _Branch(this.child, this.wire);

  final Widget child;

  /// The wire from the buses to [child].
  final _Wire wire;
}

/// Paths side by side, joined at the top (and at the bottom when
/// [bottomBus] is set).
class _Branches extends StatelessWidget {
  const _Branches({
    required this.branches,
    required this.topBus,
    this.bottomBus,
  });

  final List<_Branch> branches;
  final _Wire topBus;
  final _Wire? bottomBus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      painter: _BusPainter(
        count: branches.length,
        top: topBus,
        bottom: bottomBus,
        scheme: scheme,
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final b in branches)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    children: [
                      _WireLine(b.wire, height: 16),
                      b.child,
                      if (bottomBus != null) ...[
                        _WireLine(b.wire, height: 16),
                        Expanded(child: _WireLine.fill(b.wire)),
                      ] else
                        const Spacer(),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BusPainter extends CustomPainter {
  _BusPainter({
    required this.count,
    required this.top,
    required this.bottom,
    required this.scheme,
  });

  final int count;
  final _Wire top;
  final _Wire? bottom;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / count;
    final left = step / 2;
    final right = size.width - step / 2;
    void bus(_Wire w, double y) {
      final paint = Paint()
        ..color = _wireColor(scheme, w)
        ..strokeWidth = _wireWidth(w)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(left, y), Offset(right, y), paint);
      if (count.isOdd) {
        canvas.drawCircle(Offset(size.width / 2, y), 4, paint);
      }
    }

    bus(top, _wireWidth(top) / 2);
    final b = bottom;
    if (b != null) bus(b, size.height - _wireWidth(b) / 2);
  }

  @override
  bool shouldRepaint(_BusPainter old) =>
      old.count != count ||
      old.top != top ||
      old.bottom != bottom ||
      old.scheme != scheme;
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12);
    Widget line(_Wire w) => Container(
      width: 20,
      height: _wireWidth(w),
      color: _wireColor(scheme, w),
    );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 14,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                border: Border.all(color: scheme.primary, width: 2),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: 6),
            Text('TankLink', style: style),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            line(_Wire.added),
            const SizedBox(width: 6),
            Text('Wires you add', style: style),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            line(_Wire.existing),
            const SizedBox(width: 6),
            Text('Already there', style: style),
          ],
        ),
      ],
    );
  }
}
