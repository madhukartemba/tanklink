import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ble/pump_session.dart';
import '../ble/tanklink_uuids.dart';
import '../util/format.dart';
import '../util/nav.dart';
import '../util/error_text.dart';
import '../util/haptics.dart';
import '../help/help_button.dart';
import '../help/help_topics.dart';
import 'wiring/wiring_guide_screen.dart';

class StarterSettingsScreen extends StatefulWidget {
  const StarterSettingsScreen({super.key});

  @override
  State<StarterSettingsScreen> createState() => _StarterSettingsScreenState();
}

class _StarterSettingsScreenState extends State<StarterSettingsScreen> {
  late int _draftType;
  late int _draftPulseMs;
  bool _hydrated = false;
  bool _saving = false;

  void _hydrate(PumpSession session) {
    if (_hydrated) return;
    _draftType = session.starterType;
    _draftPulseMs = session.relayPulseMs.clamp(
      TankLinkUuids.relayPulseMsMin,
      TankLinkUuids.relayPulseMsMax,
    );
    // Until signed in the values are only defaults: keep following them.
    _hydrated = session.ready;
  }

  Future<void> _confirm() async {
    final session = context.read<PumpSession>();
    final dirty =
        _draftType != session.starterType ||
        _draftPulseMs != session.relayPulseMs;
    if (!dirty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    try {
      await session.setStarterConfig(type: _draftType, pulseMs: _draftPulseMs);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved · ${starterLabel(_draftType, _draftPulseMs)}'),
        ),
      );
      popSelf(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Couldn’t save starter: ${errorMessage(e)}')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final session = context.watch<PumpSession>();
    _hydrate(session);
    final dirty =
        _draftType != session.starterType ||
        _draftPulseMs != session.relayPulseMs;
    final twoButton = _draftType == TankLinkUuids.starterTwoButton;
    final singlePhase = _draftType == TankLinkUuids.starterSinglePhase;
    // Changing the type mid-fill would stop the motor: the pump refuses it.
    final typeLocked = _saving || session.pumpOn;

    return Scaffold(
      appBar: AppBar(title: const Text('Starter')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text(
            'How the app turns the pump motor on and off. Pick the option that '
            'matches your panel, then confirm.',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => openWiringGuide(context, fromStarter: true),
              icon: const Icon(Icons.cable_rounded, size: 18),
              label: const Text('Which one do I have? Wiring guide'),
            ),
          ),
          if (session.pumpOn) ...[
            const SizedBox(height: 8),
            Text(
              'The pump is running. Stop it to change the starter type.',
              style: TextStyle(color: scheme.error, fontSize: 14),
            ),
          ],
          const SizedBox(height: 16),
          _StarterOption(
            selected: _draftType == TankLinkUuids.starterNone,
            title: starterName(TankLinkUuids.starterNone),
            subtitle: 'Switches nothing. Only for before it is wired.',
            onTap: typeLocked
                ? null
                : () => setState(() => _draftType = TankLinkUuids.starterNone),
          ),
          _StarterOption(
            selected: twoButton,
            title: starterName(TankLinkUuids.starterTwoButton),
            subtitle:
                'A starter with Start and Stop buttons: DOL, star-delta or a '
                'submersible panel. TankLink presses them for you.',
            onTap: typeLocked
                ? null
                : () => setState(
                    () => _draftType = TankLinkUuids.starterTwoButton,
                  ),
          ),
          _StarterOption(
            selected: singlePhase,
            title: starterName(TankLinkUuids.starterSinglePhase),
            subtitle:
                'A motor turned on with only an MCB. Relay 1 switches a '
                'contactor and stays on while the pump runs.',
            onTap: typeLocked
                ? null
                : () => setState(
                    () => _draftType = TankLinkUuids.starterSinglePhase,
                  ),
          ),
          if (singlePhase) ...[
            const SizedBox(height: 12),
            const _WiringSummary(
              type: TankLinkUuids.starterSinglePhase,
              text:
                  'Relay 1 (COM and NO) switches the coil of a contactor after '
                  'the MCB. The contactor carries the motor. Relay 2 is not '
                  'used.',
            ),
          ],
          if (twoButton) ...[
            const SizedBox(height: 12),
            TitleWithHelp(
              title: 'Press length',
              topic: Help.pressLength,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'How long each button press lasts. Increase it if the motor does '
              'not switch on; decrease it if a short press is enough.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Slider(
                    min: TankLinkUuids.relayPulseMsMin.toDouble(),
                    max: TankLinkUuids.relayPulseMsMax.toDouble(),
                    divisions:
                        (TankLinkUuids.relayPulseMsMax -
                            TankLinkUuids.relayPulseMsMin) ~/
                        50,
                    value: _draftPulseMs.toDouble(),
                    label: '$_draftPulseMs ms',
                    onChanged: Haptics.slide(
                      _saving
                          ? null
                          : (v) => setState(
                              () => _draftPulseMs = (v / 50).round() * 50,
                            ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 72,
                  child: Text(
                    '$_draftPulseMs ms',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '50 ms',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    '2 s',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const _WiringSummary(
              type: TankLinkUuids.starterTwoButton,
              text:
                  'Relay 1 (COM and NO) joins across the Start button. Relay 2 '
                  '(COM and NC) goes in line with the Stop button.',
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: FilledButton(
          onPressed: _saving ? null : _confirm,
          child: _saving
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(dirty ? 'Confirm & save' : 'Done'),
        ),
      ),
    );
  }
}

class _StarterOption extends StatelessWidget {
  const _StarterOption({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: selected ? scheme.primary : scheme.outlineVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line on how the chosen starter is wired, with the way into the guide.
class _WiringSummary extends StatelessWidget {
  const _WiringSummary({required this.type, required this.text});

  final int type;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Wiring',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 6),
              Text(
                text,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => openWiringGuide(
                    context,
                    starterType: type,
                    fromStarter: true,
                  ),
                  icon: const Icon(Icons.cable_rounded, size: 18),
                  label: const Text('Steps and picture'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const WiringSafetyNote(text: WiringSafetyNote.short),
      ],
    );
  }
}
