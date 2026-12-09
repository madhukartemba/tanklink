import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../alerts/alert_bridge.dart';
import '../ble/pump_session.dart';
import '../ble/tanklink_uuids.dart';
import '../util/format.dart';
import 'pair_tank_prompt_screen.dart';
import 'settings/alerts_screen.dart';
import 'settings/tank_sensor_screen.dart';
import 'settings/wifi_screen.dart';
import 'wiring/wiring_guide_screen.dart';

/// Opens the set-up steps for the selected pump.
void openSetup(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const SetupScreen()),
  );
}

/// The steps that get a new pump working: wire the starter, pair a tank
/// sensor, Wi-Fi (optional) and alerts. Shown after adding a pump, and from
/// the pump's settings.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  /// Alerts are a setting of this phone, read from Android. Null until read,
  /// or when this phone can't show them.
  bool? _alertsOn;
  bool _alertsSupported = false;

  @override
  void initState() {
    super.initState();
    _readAlerts();
  }

  Future<void> _readAlerts() async {
    final supported = await AlertBridge.isSupported();
    final enabled = supported && await AlertBridge.isEnabled();
    final perms = supported
        ? await AlertBridge.permissions()
        : (notifications: false, scan: false);
    if (!mounted) return;
    setState(() {
      _alertsSupported = supported;
      _alertsOn = enabled && perms.notifications && perms.scan;
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => screen),
    );
    if (mounted) await _readAlerts();
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<PumpSession>();
    final scheme = Theme.of(context).colorScheme;
    final name = session.selected?.name ?? 'Your pump';
    final ready = session.ready && !session.pumpUpdating;
    final starterSet =
        session.settingsLoaded &&
        session.starterType != TankLinkUuids.starterNone;
    final wifi = session.wifiStatus;

    final steps = <_Step>[
      _Step(
        icon: Icons.cable_rounded,
        title: 'Connect the motor',
        text: starterSet
            ? 'Starter: ${starterName(session.starterType)}'
            : 'Wire TankLink to your motor’s starter panel, then set the '
                  'starter type. The guide has pictures for each panel.',
        done: starterSet,
        onTap: () => openWiringGuide(
          context,
          starterType: starterSet ? session.starterType : null,
        ),
      ),
      _Step(
        icon: Icons.sensors_rounded,
        title: 'Pair a tank sensor',
        text: session.tankBound
            ? 'Paired. Set what its inputs are wired to on the sensor’s page.'
            : 'So the pump knows when the tank is full and stops by itself.',
        done: session.tankBound,
        onTap: ready
            ? () => _open(
                session.tankBound
                    ? const TankSensorScreen()
                    : const PairTankPromptScreen(),
              )
            : null,
      ),
      if (wifi != null)
        _Step(
          icon: Icons.wifi_rounded,
          title: 'Home Wi-Fi',
          optional: true,
          text: wifi.state == WifiState.connected
              ? WifiScreen.stateText(wifi)
              : 'Control the pump from anywhere at home, and let it update '
                    'itself.',
          done: wifi.state == WifiState.connected,
          onTap: ready ? () => _open(const WifiScreen()) : null,
        ),
      if (_alertsSupported)
        _Step(
          icon: Icons.notifications_outlined,
          title: 'Alerts on this phone',
          text: _alertsOn == true
              ? 'On'
              : 'Tank full, power cut and more, even with the app closed.',
          done: _alertsOn == true,
          onTap: () => _open(const AlertsScreen()),
        ),
    ];
    final done = steps.where((s) => s.done).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Set up')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          Text(
            name,
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            '$done of ${steps.length} done. You can come back here from the '
            'pump’s settings.',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
          ),
          if (!session.ready) ...[
            const SizedBox(height: 12),
            Text(
              'Not connected. Go near the pump to do the steps that need it.',
              style: TextStyle(color: scheme.error, height: 1.35),
            ),
          ],
          const SizedBox(height: 16),
          for (var i = 0; i < steps.length; i++)
            _StepTile(number: i + 1, step: steps[i]),
          const SizedBox(height: 20),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: () =>
                Navigator.of(context).popUntil((route) => route.isFirst),
            child: Text(done == steps.length ? 'Done' : 'Finish later'),
          ),
        ],
      ),
    );
  }
}

class _Step {
  const _Step({
    required this.icon,
    required this.title,
    required this.text,
    required this.done,
    required this.onTap,
    this.optional = false,
  });

  final IconData icon;
  final String title;
  final String text;
  final bool done;
  final bool optional;
  final VoidCallback? onTap;
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.number, required this.step});

  final int number;
  final _Step step;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: step.done
          ? scheme.primaryContainer.withValues(alpha: 0.45)
          : scheme.surfaceContainerHigh,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: step.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: step.done
                    ? scheme.primary
                    : scheme.secondaryContainer,
                child: step.done
                    ? Icon(Icons.check_rounded, size: 18, color: scheme.onPrimary)
                    : Text(
                        '$number',
                        style: TextStyle(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(step.icon, size: 20, color: scheme.onSurface),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            step.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        if (step.optional) ...[
                          const SizedBox(width: 6),
                          Text(
                            'Optional',
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      step.text,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: step.onTap == null
                    ? scheme.outlineVariant
                    : scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
