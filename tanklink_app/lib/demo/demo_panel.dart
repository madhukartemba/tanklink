import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../ble/tanklink_uuids.dart';
import 'demo_world.dart';
import 'sim/pump_sim.dart';
import 'sim/tank_sensor_sim.dart';

/// The demo app's controls, over every page: a "Demo" tab at the screen's
/// edge opens a panel to do what you would do at the pump and the tanks
/// (press the button, cut the power, fill or empty a tank, ...).
class DemoOverlay extends StatefulWidget {
  const DemoOverlay({super.key, required this.world, required this.child});

  final DemoWorld world;
  final Widget child;

  @override
  State<DemoOverlay> createState() => _DemoOverlayState();
}

class _DemoOverlayState extends State<DemoOverlay> {
  bool _open = false;
  double _tabY = 0.55;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    return Stack(
      children: [
        widget.child,
        if (!_open)
          Positioned(
            right: 0,
            top: size.height * _tabY,
            child: GestureDetector(
              onTap: () => setState(() => _open = true),
              onVerticalDragUpdate: (d) => setState(() {
                _tabY = (_tabY + d.delta.dy / size.height).clamp(0.1, 0.85);
              }),
              child: Material(
                color: scheme.tertiary,
                elevation: 4,
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: Text(
                      'DEMO',
                      style: TextStyle(
                        color: scheme.onTertiary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_open)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _open = false),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
            ),
          ),
        if (_open)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: size.height * 0.86,
            // Its own Overlay: sliders and tooltips need one, and this sits
            // above the app's navigator.
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (_) => _Panel(
                    world: widget.world,
                    onClose: () => setState(() => _open = false),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.world, required this.onClose});

  final DemoWorld world;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      elevation: 8,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: world,
        builder: (context, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Demo controls', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                children: [
                  _BeepCard(world: world),
                  for (final p in world.pumps) _PumpCard(world: world, pump: p),
                  for (final t in world.tanks) _TankCard(world: world, tank: t),
                  _WorldCard(world: world),
                  const _WifiHelpCard(),
                  const _ResetCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, this.subtitle, required this.children});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

Widget _buttons(List<(String, VoidCallback?)> items) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final (label, onTap) in items)
      OutlinedButton(onPressed: onTap, child: Text(label)),
  ],
);

Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(label),
      value: value,
      onChanged: onChanged,
    );

String _ago(DateTime t) {
  final s = DateTime.now().difference(t).inSeconds;
  if (s < 60) return '$s s ago';
  return '${s ~/ 60} min ago';
}

const _soundNames = [
  'click', 'tick', 'long beep', 'double beep', 'triple beep', 'rising',
  'falling', 'chirp', 'alarm',
];

const _eventNames = [
  'button', 'pump started', 'pump stopped', 'tank full', 'auto-off',
  'auto-fill', 'schedule', 'start refused', 'alert', 'pairing',
  'phone signed in', 'power up', 'tank switched', 'battery low',
];

class _BeepCard extends StatelessWidget {
  const _BeepCard({required this.world});

  final DemoWorld world;

  @override
  Widget build(BuildContext context) {
    final beeps = [
      for (final p in world.pumps)
        if (p.lastBeep != null) (p, p.lastBeep!),
    ]..sort((a, b) => b.$2.at.compareTo(a.$2.at));
    final last = beeps.firstOrNull;
    final text = last == null
        ? 'None yet'
        : '${_pumpTitle(last.$1)}: ${_soundNames[last.$2.sound]}'
              '${last.$2.event == null ? ' (sound test)' : ', ${_eventNames[last.$2.event!]}'}'
              ' · ${_ago(last.$2.at)}';
    return _Section(title: 'Last buzzer sound', children: [Text(text)]);
  }
}

String _pumpTitle(PumpSim p) =>
    p.name.isEmpty ? 'New pump #${p.serial}' : '${p.name} #${p.serial}';

class _PumpCard extends StatelessWidget {
  const _PumpCard({required this.world, required this.pump});

  final DemoWorld world;
  final PumpSim pump;

  String _status() {
    final p = pump;
    if (!p.powered) return 'No power';
    if (p.rebooting) return 'Restarting';
    final parts = <String>[];
    if (p.on) {
      final s = p.runSeconds;
      final water = p.starterType == TankLinkUuids.starterNone
          ? ' (starter not set: no water)'
          : p.sourceDry
          ? ' (source dry: no water)'
          : '';
      parts.add('Running ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}$water');
    } else if (p.motorRunning) {
      parts.add('Off, but the motor runs (starter stuck)');
    } else {
      parts.add('Off');
    }
    final slot = p.slots[p.active];
    if (slot != null) parts.add('Tank: ${slot.name}');
    if (p.pairingOpen) {
      parts.add('Phone pairing open ${p.pairUntil!.difference(DateTime.now()).inSeconds} s');
    }
    if (p.tankPairingOpen) parts.add('Tank pairing open');
    final phones = p.phones.where((t) => t != null).length;
    parts.add(phones == 0 ? 'No phones' : '$phones phone${phones == 1 ? '' : 's'}');
    parts.add(switch (p.wifiState) {
      0 => 'No Wi-Fi',
      1 => 'Wi-Fi: joining ${p.wifiSsid}',
      2 => 'Wi-Fi: ${p.wifiSsid} (${p.loopbackIp})',
      3 => 'Wi-Fi: wrong password',
      _ => 'Wi-Fi: network not found',
    });
    if (p.otaActive) {
      final (done, size) = p.otaProgress;
      parts.add('Updating ${size == 0 ? 0 : done * 100 ~/ size} %');
    }
    if (!p.clockValid) parts.add('No clock');
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final p = pump;
    final up = p.powered && !p.rebooting;
    return _Section(
      title: 'Pump ${_pumpTitle(p)} · ${p.fw.join('.')}',
      subtitle: _status(),
      children: [
        const Text('The button'),
        const SizedBox(height: 6),
        _buttons([
          (p.on ? 'Press (stop)' : 'Hold 1 s (start)', up ? p.buttonStartStop : null),
          ('Double tap (next tank)', up ? p.buttonDoubleTap : null),
          ('Hold 5 s (pairing)', up ? p.buttonHoldPairing : null),
          ('Hold 15 s (reset)', up ? p.buttonHoldReset : null),
        ]),
        const SizedBox(height: 10),
        _buttons([
          if (p.powered) ('Cut the power', p.powerCut) else ('Power back on', p.powerOn),
        ]),
        _switch(
          'Near this phone (Bluetooth)',
          world.pumpInRange(p),
          (v) => world.setFar(p, !v),
        ),
        _switch('Internet on its Wi-Fi', p.internetUp, (v) {
          p.internetUp = v;
          world.changed();
        }),
        _switch('Clock battery good', p.rtcBatteryOk, (v) {
          p.rtcBatteryOk = v;
          world.changed();
        }),
        if (p.slots.whereType<SimSlot>().length > 1) ...[
          const Text('The valve sends the water to'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              ChoiceChip(
                label: const Text('The selected tank'),
                selected: p.valveSlot == null,
                onSelected: (_) {
                  p.valveSlot = null;
                  world.changed();
                },
              ),
              for (var i = 0; i < p.slots.length; i++)
                if (p.slots[i] case final s?)
                  ChoiceChip(
                    label: Text(s.name.isEmpty ? 'Tank ${i + 1}' : s.name),
                    selected: p.valveSlot == i,
                    onSelected: (_) {
                      p.valveSlot = i;
                      world.changed();
                    },
                  ),
            ],
          ),
        ],
        _switch('Water source dry', p.sourceDry, (v) {
          p.sourceDry = v;
          world.changed();
        }),
        _switch('Starter stuck on', p.starterStuck, (v) {
          p.starterStuck = v;
          world.changed();
        }),
      ],
    );
  }
}

class _TankCard extends StatelessWidget {
  const _TankCard({required this.world, required this.tank});

  final DemoWorld world;
  final TankSensorSim tank;

  @override
  Widget build(BuildContext context) {
    final t = tank;
    final pump = world.pumpOf(t);
    final paired = pump == null ? 'Not paired' : 'Paired with ${_pumpTitle(pump)}';
    final state = [
      paired,
      if (t.pairing) 'pairing ${t.pairingUntil!.difference(DateTime.now()).inSeconds} s',
      if (t.bleOpen) 'Bluetooth open',
      'next update in ${t.nextSend.difference(DateTime.now()).inSeconds.clamp(0, 99999)} s',
      'floats ${t.flags.toRadixString(2).padLeft(4, '0')}',
      if (t.pin2 == Pin2.flow) t.inflow ? 'water arriving' : 'no water',
    ].join(' · ');
    return _Section(
      title: '${t.label} #${t.serial} · ${t.fw.join('.')}',
      subtitle: state,
      children: [
        _Level(
          label: t.pin2 == Pin2.secondTank ? 'Tank on input 1' : 'Water',
          value: t.levelA,
          onChanged: (v) {
            t.levelA = v;
            world.changed();
          },
        ),
        if (t.pin2 == Pin2.secondTank)
          _Level(
            label: 'Tank on input 2',
            value: t.levelB,
            onChanged: (v) {
              t.levelB = v;
              world.changed();
            },
          ),
        const SizedBox(height: 4),
        const Text('Input 2 is wired to'),
        const SizedBox(height: 6),
        SegmentedButton<Pin2>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: Pin2.none, label: Text('Nothing')),
            ButtonSegment(value: Pin2.emptyFloat, label: Text('Low float')),
            ButtonSegment(value: Pin2.secondTank, label: Text('2nd tank')),
            ButtonSegment(value: Pin2.flow, label: Text('Flow')),
          ],
          selected: {t.pin2},
          onSelectionChanged: (s) {
            t.pin2 = s.first;
            world.changed();
          },
        ),
        _Level(
          label: 'Battery',
          value: t.battery.toDouble(),
          onChanged: (v) {
            t.battery = v.round().clamp(1, 100);
            world.changed();
          },
        ),
        _switch('In radio range of its pump', !t.outOfRange, (v) {
          t.outOfRange = !v;
          world.changed();
        }),
        const Text('Its light code'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            for (final (code, label) in const [
              (0, 'None'),
              (TankLinkUuids.tankErrLoraMissing, 'Radio missing'),
              (TankLinkUuids.tankErrBattery, 'Battery'),
              (TankLinkUuids.tankErrUpdateFailed, 'Update failed'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: t.fault == code,
                onSelected: (_) {
                  t.fault = code;
                  world.changed();
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        _buttons([
          ('Press (send now, Bluetooth 10 s)', () => world.tankPress(t)),
          ('Hold 3 s (pair)', () => world.tankHold(t)),
        ]),
      ],
    );
  }
}

class _Level extends StatelessWidget {
  const _Level({required this.label, required this.value, required this.onChanged});

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 120, child: Text(label)),
        Expanded(
          child: Slider(value: value.clamp(0, 100), max: 100, onChanged: onChanged),
        ),
        SizedBox(width: 44, child: Text('${value.round()} %', textAlign: TextAlign.end)),
      ],
    );
  }
}

class _WorldCard extends StatelessWidget {
  const _WorldCard({required this.world});

  final DemoWorld world;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: 'Water',
      subtitle: 'Water flows only while the pump runs with a starter set, '
          'into the selected tank.',
      children: [
        Row(
          children: [
            const SizedBox(width: 120, child: Text('Fills per minute')),
            Expanded(
              child: Slider(
                value: world.fillPerMin,
                min: 2,
                max: 60,
                onChanged: (v) {
                  world.fillPerMin = v;
                  world.changed();
                },
              ),
            ),
            SizedBox(
              width: 44,
              child: Text('${world.fillPerMin.round()} %', textAlign: TextAlign.end),
            ),
          ],
        ),
        Row(
          children: [
            const SizedBox(width: 120, child: Text('Used per minute')),
            Expanded(
              child: Slider(
                value: world.usePerMin,
                max: 10,
                onChanged: (v) {
                  world.usePerMin = v;
                  world.changed();
                },
              ),
            ),
            SizedBox(
              width: 44,
              child: Text(
                '${world.usePerMin.toStringAsFixed(1)} %',
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _buttons([('Add a new tank sensor', world.addSpareSensor)]),
      ],
    );
  }
}

class _WifiHelpCard extends StatelessWidget {
  const _WifiHelpCard();

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: 'Demo Wi-Fi networks',
      children: [
        for (final n in simNetworks)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '${n.ssid}: ${switch ((n.auth, n.rejects)) {
                (0, _) => 'open, no password',
                (2, _) => 'Enterprise, not supported',
                (_, true) => 'every password is wrong',
                _ => 'any password of 8 or more characters',
              }}',
            ),
          ),
        const Text('Any other name: not found.'),
      ],
    );
  }
}

class _ResetCard extends StatefulWidget {
  const _ResetCard();

  @override
  State<_ResetCard> createState() => _ResetCardState();
}

class _ResetCardState extends State<_ResetCard> {
  bool _armed = false;
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: 'Start over',
      subtitle: 'Back to the starting pumps and tanks. This phone forgets '
          'everything the demo saved, and the app closes.',
      children: [
        if (_done)
          const Text('Done. Open the app again.')
        else
          FilledButton.tonal(
            onPressed: () async {
              if (!_armed) {
                setState(() => _armed = true);
                return;
              }
              await DemoWorld.reset();
              setState(() => _done = true);
              await Future<void>.delayed(const Duration(seconds: 1));
              exit(0);
            },
            child: Text(_armed ? 'Tap again to reset' : 'Reset the demo'),
          ),
      ],
    );
  }
}
