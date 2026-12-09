import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../ble/pump_session.dart';
import '../../ble/tanklink_uuids.dart';
import '../../util/format.dart';
import '../starter_settings_screen.dart';
import 'pump_terminals_picture.dart';
import 'wiring_diagram.dart';

/// Opens the wiring guide, or straight at one panel type's page when
/// [starterType] is a wired type. [fromStarter] hides the way back to the
/// Starter screen, which is already open underneath.
void openWiringGuide(
  BuildContext context, {
  int? starterType,
  bool fromStarter = false,
}) {
  final panel = _panels.where((p) => p.starterType == starterType).firstOrNull;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => panel == null
          ? WiringGuideScreen(fromStarter: fromStarter)
          : _PanelScreen(panel: panel, fromStarter: fromStarter),
    ),
  );
}

/// One kind of motor panel and how to wire TankLink into it. Everything here
/// must match what `relay_control.c` does with the relays.
class _Panel {
  const _Panel({
    required this.starterType,
    required this.title,
    required this.shortTitle,
    required this.lookFor,
    required this.examples,
    required this.diagram,
    required this.need,
    required this.steps,
    required this.howItWorks,
    required this.goodToKnow,
    required this.mistakes,
    required this.safety,
  });

  final int starterType;
  final String title;

  /// For the page's app bar, where [title] is too long.
  final String shortTitle;

  /// How to recognise this panel.
  final String lookFor;
  final String examples;
  final Widget diagram;
  final List<String> need;
  final List<String> steps;
  final List<String> howItWorks;
  final List<String> goodToKnow;
  final List<String> mistakes;
  final String safety;
}

const _panels = [
  _Panel(
    starterType: TankLinkUuids.starterTwoButton,
    title: 'Starter with Start and Stop buttons',
    shortTitle: 'Start and Stop buttons',
    lookFor:
        'Two push buttons, often green and red, marked ON or START and OFF or '
        'STOP. They spring back when you let go.',
    examples:
        'DOL starters, star-delta starters, and submersible pump panels with '
        'ON and OFF buttons.',
    diagram: TwoButtonDiagram(),
    need: [
      'Four wires from TankLink to the starter: two for the Start button, two '
          'for the Stop button. Use wire rated for mains, like the starter’s '
          'own button wires.',
    ],
    steps: [
      'Turn off the MCB that feeds the starter, and check that the motor '
          'can’t start.',
      'On the TankLink unit, lift the TankLink plate. The six relay screws '
          'are under it, and the wires go in through the slot in front.',
      'Start button: connect relay 1 COM and relay 1 NO to the button’s two '
          'screws. Leave the button’s own wires where they are.',
      'Stop button: take all the wires off one of its screws and connect them '
          'to relay 2 COM. Connect relay 2 NC to the screw you just freed.',
      'Put the TankLink plate back. Turn the power back on. The starter’s own '
          'buttons should work as before.',
      'In the app, set Starter to Two-button starter.',
      'Start the pump from the app and check the motor keeps running after '
          'the click. Then stop it from the app and check the motor stops.',
    ],
    howItWorks: [
      'Turn on: TankLink presses Start (relay 1).',
      'Turn off: TankLink presses Stop (relay 2).',
      'When TankLink restarts, it presses Stop first, for safety.',
      'During an update or setup, the pump stops and won’t start.',
      'If TankLink has no power, relay 2 stays closed, so the starter’s own '
          'buttons keep working.',
    ],
    goodToKnow: [
      'TankLink can’t see the motor, only the buttons it pressed. A motor '
          'started with the starter’s own Start button isn’t stopped when the '
          'tank is full, and auto-off doesn’t apply. Start from the app or the '
          'pump’s button instead.',
      'If the motor is stopped at the starter (its Stop button or a tripped '
          'overload), the app still shows it running until the tank is full or '
          'auto-off. Stop it in the app too.',
      'If the motor doesn’t start, or stops as soon as the press ends, make '
          'the press length longer in Starter.',
    ],
    mistakes: [
      'Relay 2 on NO instead of NC: the motor won’t start at all.',
      'Relay 2 joined across the Stop button instead of in line with it: Stop '
          'in the app does nothing.',
      'A wire left on the Stop screw you freed: the motor can keep running '
          'when the app presses Stop.',
      'Relay 1 on NC instead of NO: the motor starts by itself whenever the '
          'power is on.',
    ],
    safety:
        'Turn off the power before wiring. The button wires carry mains. '
        'TankLink’s relays are rated up to 250 V AC: check the coil voltage '
        'printed on the starter’s contactor. If it is 415 V, as on many '
        'three-phase starters, don’t connect TankLink to it; ask an '
        'electrician. Never run the motor’s own power through TankLink.',
  ),
  _Panel(
    starterType: TankLinkUuids.starterSinglePhase,
    title: 'MCB only, no starter',
    shortTitle: 'MCB only, no starter',
    lookFor:
        'You turn the motor on with an MCB or a switch that stays where you '
        'put it. There are no Start and Stop buttons.',
    examples:
        'Single-phase monoblock, self-priming and openwell pumps, and '
        'submersible control boxes with only a switch.',
    diagram: SinglePhaseDiagram(),
    need: [
      'A contactor after the MCB, rated for the motor, with a coil for your '
          'supply (usually 230 V AC). An electrician can choose and fit it.',
      'Two wires from TankLink: relay 1 COM and NO. Use wire rated for mains.',
    ],
    steps: [
      'Turn off the MCB.',
      'Fit the contactor so the motor’s power goes from the MCB, through the '
          'contactor’s main contacts, to the motor.',
      'On the TankLink unit, lift the TankLink plate. The relay screws are '
          'under it, and the wires go in through the slot in front.',
      'Coil: connect live from after the MCB to relay 1 COM, relay 1 NO to the '
          'coil’s A1, and the coil’s A2 to neutral.',
      'Leave the other four screws empty, including all of relay 2.',
      'Put the TankLink plate back. Turn the MCB on. The motor should stay '
          'off.',
      'In the app, set Starter to Single-phase MCB starter.',
      'Start and stop the pump once from the app while you watch the motor.',
    ],
    howItWorks: [
      'Turn on: relay 1 closes and stays closed.',
      'Turn off: relay 1 opens.',
      'Power cut or restart: relay 1 opens, and the pump stays off until it is '
          'started again.',
      'During an update or setup, the pump stops and won’t start.',
    ],
    goodToKnow: [
      'The MCB still protects the motor. Turning it off stops the motor, '
          'whatever the app shows.',
      'TankLink can’t see the motor. If the MCB trips, the app still shows it '
          'running until the tank is full or auto-off. Stop it in the app too.',
    ],
    mistakes: [
      'The motor’s power wired through relay 1. The relay only switches the '
          'contactor’s coil.',
      'Relay 1 on NC instead of NO: the motor runs whenever TankLink is off.',
    ],
    safety:
        'Turn off the power before wiring. The coil wires carry mains (230 V). '
        'TankLink’s relays are rated up to 250 V AC. Use a contactor whose coil '
        'matches your supply, and never run the motor’s own power through '
        'TankLink. If you are unsure, ask an electrician.',
  ),
];

/// Starting point: pick the panel you have.
class WiringGuideScreen extends StatelessWidget {
  const WiringGuideScreen({super.key, this.fromStarter = false});

  final bool fromStarter;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<PumpSession>();
    final scheme = Theme.of(context).colorScheme;
    final known = session.ready && session.settingsLoaded;
    return Scaffold(
      appBar: AppBar(title: const Text('Wiring guide')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            'How to connect TankLink to the panel that turns your motor on and '
            'off. Find your panel below.',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
          ),
          if (known) ...[
            const SizedBox(height: 8),
            Text(
              'This pump is set to: ${starterName(session.starterType)}.',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 20),
          const _Heading('Which panel do you have?'),
          for (final p in _panels)
            _PanelCard(
              panel: p,
              current: known && session.starterType == p.starterType,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      _PanelScreen(panel: p, fromStarter: fromStarter),
                ),
              ),
            ),
          const _Note(
            title: 'Something else?',
            body:
                'For example a panel with its own water-level controller. Ask '
                'an electrician before connecting TankLink to it.',
          ),
          const SizedBox(height: 20),
          const _Heading('TankLink’s relay screws'),
          Text(
            'Under the TankLink plate on the lid are six screws, three for each '
            'relay. Relay 1 is on the left. When TankLink has no power, both '
            'relays are off.',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
          ),
          const SizedBox(height: 10),
          const PumpTerminalsPicture(),
          const SizedBox(height: 12),
          const _Terminal(name: 'COM', text: 'Common: one side of the switch.'),
          const _Terminal(
            name: 'NO',
            text: 'Normally open: joined to COM only while the relay is on.',
          ),
          const _Terminal(
            name: 'NC',
            text:
                'Normally closed: joined to COM except while the relay is on.',
          ),
          const SizedBox(height: 20),
          const _Heading('The Starter setting'),
          Text(
            'Tell the pump which panel it is wired to. Until then it switches '
            'nothing: the app can show the pump running while the motor stays '
            'off.',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
          ),
          if (!fromStarter) ...[
            const SizedBox(height: 8),
            _StarterButton(session: session),
          ],
        ],
      ),
    );
  }
}

/// One panel type: picture, steps and what to watch for.
class _PanelScreen extends StatelessWidget {
  const _PanelScreen({required this.panel, required this.fromStarter});

  final _Panel panel;
  final bool fromStarter;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<PumpSession>();
    final scheme = Theme.of(context).colorScheme;
    final known = session.ready && session.settingsLoaded;
    final isSet = known && session.starterType == panel.starterType;
    final body = TextStyle(color: scheme.onSurfaceVariant, height: 1.4);
    return Scaffold(
      appBar: AppBar(title: Text(panel.shortTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(panel.lookFor, style: body),
          const SizedBox(height: 4),
          Text(
            panel.examples,
            style: body.copyWith(fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  isSet
                      ? Icons.check_circle_rounded
                      : Icons.electrical_services_outlined,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isSet
                        ? 'This pump is set to ${starterName(panel.starterType)}'
                        : 'Starter setting: ${starterName(panel.starterType)}',
                    style: TextStyle(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!isSet && !fromStarter && session.ready)
                  TextButton(
                    onPressed: () => _openStarter(context),
                    child: const Text('Set it'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _Heading('On the TankLink unit'),
          PumpTerminalsPicture(starterType: panel.starterType),
          const SizedBox(height: 20),
          const _Heading('At the starter'),
          panel.diagram,
          const SizedBox(height: 20),
          const _Heading('You need'),
          _Bullets(panel.need),
          const SizedBox(height: 16),
          const _Heading('Steps'),
          for (var i = 0; i < panel.steps.length; i++)
            _Step(number: i + 1, text: panel.steps[i]),
          const SizedBox(height: 16),
          const _Heading('How it works'),
          _Bullets(panel.howItWorks),
          const SizedBox(height: 16),
          const _Heading('Good to know'),
          _Bullets(panel.goodToKnow),
          const SizedBox(height: 16),
          const _Heading('Common mistakes'),
          _Bullets(panel.mistakes),
          const SizedBox(height: 16),
          WiringSafetyNote(text: panel.safety),
        ],
      ),
    );
  }
}

void _openStarter(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const StarterSettingsScreen()),
  );
}

class _StarterButton extends StatelessWidget {
  const _StarterButton({required this.session});

  final PumpSession session;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: FilledButton.tonalIcon(
        onPressed: session.ready ? () => _openStarter(context) : null,
        icon: const Icon(Icons.electrical_services_outlined),
        label: Text(
          session.ready ? 'Open Starter setting' : 'Connect to set the starter',
        ),
      ),
    );
  }
}

/// The red "turn the power off" box. Also shown on the Starter screen.
class WiringSafetyNote extends StatelessWidget {
  const WiringSafetyNote({super.key, required this.text});

  /// The short version, for where the guide is one tap away.
  static const short =
      'Turn off the power before wiring. TankLink only switches the starter’s '
      'control wires, which carry mains. Never run the motor’s own power '
      'through it. If you are unsure, ask an electrician.';

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}

class _PanelCard extends StatelessWidget {
  const _PanelCard({
    required this.panel,
    required this.current,
    required this.onTap,
  });

  final _Panel panel;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: current
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        panel.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        panel.lookFor,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        panel.examples,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                          height: 1.35,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                      if (current) ...[
                        const SizedBox(height: 6),
                        Text(
                          'This pump is set up for it',
                          style: TextStyle(
                            color: scheme.primary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _Terminal extends StatelessWidget {
  const _Terminal({required this.name, required this.text});

  final String name;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            padding: const EdgeInsets.symmetric(vertical: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              name,
              style: TextStyle(
                color: scheme.onPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bullets extends StatelessWidget {
  const _Bullets(this.lines);

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      height: 1.4,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•  ', style: style),
                Expanded(child: Text(line, style: style)),
              ],
            ),
          ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: scheme.primaryContainer,
            child: Text(
              '$number',
              style: TextStyle(
                color: scheme.onPrimaryContainer,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: scheme.onSurface, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
