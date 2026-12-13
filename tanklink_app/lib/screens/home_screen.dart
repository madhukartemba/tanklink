import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../alerts/alerts_prompt.dart';
import '../ble/pump_session.dart';
import '../ble/tanklink_uuids.dart';
import '../link/pump_link.dart';
import '../update/app_self_update.dart';
import '../update/home_update_banner.dart';
import '../update/firmware_update.dart';
import '../update/github_release_util.dart';
import '../util/haptics.dart';
import 'add_pump_screen.dart';
import 'pump_list_screen.dart';
import 'pump_settings_sheet.dart';
import 'home/tank_hero.dart';
import 'home/home_banners.dart';
import 'home/pump_controls.dart';
import 'home/home_header.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  /// Looks for updates every [updateCheckInterval] while the app is in the
  /// foreground, so an app left open for days still finds new releases.
  Timer? _updateTimer;

  /// The one-time alerts permission prompt has been started (see build).
  bool _alertPromptStarted = false;

  late final PumpSession _session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startUpdateChecks());
    _session = context.read<PumpSession>();
    _session.addListener(_feel);
  }

  // What the pump did, felt as well as seen: connecting, the motor starting
  // and stopping (whoever started it), the tank filling up, a new problem.
  bool _wasReady = false;
  bool _wasOn = false;
  bool _wasFailed = false;
  String? _wasError;
  String? _wasFault;

  void _feel() {
    final s = _session;
    final ready = s.ready;
    final on = ready && s.pumpOn;
    final visible =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (visible) {
      if (ready && !_wasReady) {
        Haptics.play(Haptic.connected);
      } else if (ready && _wasReady && on != _wasOn) {
        final full = s.tankBound && s.tankOnline && s.tankFull;
        Haptics.play(
          on
              ? Haptic.pumpStart
              : full
              ? Haptic.tankFull
              : Haptic.pumpStop,
        );
      }
      if (ready && s.pumpErrorTitle != null && _wasError == null) {
        Haptics.play(Haptic.error);
      } else if (ready && s.tankFaultTitle != null && _wasFault == null) {
        Haptics.play(Haptic.warning);
      }
      if (s.connectFailed && !_wasFailed) Haptics.play(Haptic.warning);
    }
    _wasReady = ready;
    _wasOn = on;
    _wasFailed = s.connectFailed;
    _wasError = ready ? s.pumpErrorTitle : null;
    _wasFault = ready ? s.tankFaultTitle : null;
  }

  @override
  void dispose() {
    _session.removeListener(_feel);
    _updateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _checkForUpdates() {
    if (!mounted) return;
    context.read<PumpFirmwareUpdate>().checkForUpdates();
    context.read<TankFirmwareUpdate>().checkForUpdates();
    context.read<AppSelfUpdate>().checkForUpdates();
  }

  /// Checks now (skipped if checked in the last few minutes), then on a timer.
  void _startUpdateChecks() {
    _checkForUpdates();
    _updateTimer?.cancel();
    _updateTimer = Timer.periodic(
      updateCheckInterval,
      (_) => _checkForUpdates(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<PumpSession>().onAppResumed();
      _startUpdateChecks();
    } else if (state == AppLifecycleState.paused) {
      _updateTimer?.cancel();
      _updateTimer = null;
    }
  }

  Future<void> _setPump(bool on) async {
    // Starting already got its feedback from the slider.
    if (!on) Haptics.play(Haptic.confirm);
    final session = context.read<PumpSession>();
    if (on && session.tankWasFull) {
      final ok = await _confirmWasFull(session);
      if (!ok || !mounted) return;
      await session.setPump(true, confirmed: true);
      return;
    }
    await session.setPump(on);
  }

  /// The tank was full when last heard and hasn't reported since.
  Future<bool> _confirmWasFull(PumpSession session) async {
    Haptics.play(Haptic.warning);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tank may be full'),
        content: Text(
          '${session.activeTankName} was full when it last reported, and it '
          'hasn’t reported since. Start anyway? The pump stops when the tank '
          'reports full again, or at auto-off.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Start anyway'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  String _autoOffSuffix(PumpSession session) {
    if (session.autoOffMin <= 0) return '';
    final m = session.autoOffMin;
    final auto = m < 60
        ? '${m}m'
        : '${m ~/ 60}h${m % 60 == 0 ? '' : ' ${m % 60}m'}';
    return ' · auto-off $auto';
  }

  String _statusLine(PumpSession session, bool ready) {
    if (!ready) {
      if (session.connected && session.protocolMismatch) return 'Update needed';
      return session.connecting ? 'Connecting…' : 'Not connected';
    }
    if (session.pumpUpdating && !session.pumpOn) {
      return 'Updating pump…';
    }
    if (session.pumpOn) {
      // The flow sensor hasn't seen water yet: say how long the pump waits.
      if (session.waitingForWater) {
        final left = session.flowPrimeSec - session.runSeconds;
        return 'Running · ${session.runLabel} · '
            '${left > 0 ? 'waiting for water, ${left}s' : 'no water yet'}';
      }
      return 'Running · ${session.runLabel}${_autoOffSuffix(session)}';
    }
    if (session.autoOffMin > 0) {
      return 'Stopped${_autoOffSuffix(session)}';
    }
    return 'Stopped';
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<PumpSession>();
    final pump = session.selected;
    final scheme = Theme.of(context).colorScheme;
    final ready = session.ready;
    final linked = session.authed && session.connected;
    // First time a pump is on screen: explain and ask for notifications.
    if (pump != null && !_alertPromptStarted) {
      _alertPromptStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(askForAlertsOnce(context));
      });
    }

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TopBar(
                onPumps: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PumpListScreen(),
                    ),
                  );
                },
                onAdd: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AddPumpScreen(),
                    ),
                  );
                },
              ),
              if (pump == null) ...[
                // App updates don't need a pump.
                const HomeUpdateBannerSection(),
                Expanded(child: EmptyState(scheme: scheme)),
              ] else ...[
                const SizedBox(height: 10),
                PumpHeader(
                  pump: pump,
                  connecting: session.connecting,
                  connected: ready,
                  bleRssiDbm: session.connected ? session.bleRssiDbm : null,
                  overWifi: session.link == LinkKind.wifi,
                  status: session.status,
                  onOpenList: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PumpListScreen(),
                      ),
                    );
                  },
                  onSettings: () => showPumpSettingsSheet(context),
                  onRename: () => showRenamePumpDialog(context, pump),
                ),
                if (ready && session.multiTank) ...[
                  const SizedBox(height: 10),
                  TankChips(session: session),
                ],
                const HomeUpdateBannerSection(),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (ready && session.pumpNotice != null) ...[
                          PumpNoticeBanner(
                            text: session.pumpNotice!,
                            onDismiss: session.dismissNotice,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (linked && session.pumpUpdatingElsewhere) ...[
                          PumpUpdatingBanner(
                            session: session,
                            total: session.wifiStatus?.availableSize ?? 0,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (session.connectFailed &&
                            !session.connecting &&
                            !session.connected) ...[
                          ConnectFailedBanner(session: session),
                          const SizedBox(height: 8),
                        ],
                        if (linked && session.protocolMismatch) ...[
                          ProtocolMismatchBanner(session: session),
                          const SizedBox(height: 8),
                        ],
                        if (ready &&
                            session.settingsLoaded &&
                            session.starterType ==
                                TankLinkUuids.starterNone) ...[
                          const StarterSetupBanner(),
                          const SizedBox(height: 8),
                        ],
                        if (ready && session.fillInterruption != null) ...[
                          FillInterruptedBanner(
                            event: session.fillInterruption!,
                            onDismiss: session.dismissFillInterruption,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (ready &&
                            session.clockLostPower &&
                            !session.clockLostDismissed) ...[
                          ClockBatteryBanner(
                            onDismiss: session.dismissClockLost,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (ready && session.pumpErrorTitle != null) ...[
                          PumpErrorBanner(session: session),
                          const SizedBox(height: 8),
                        ],
                        if (ready && session.tankFaultTitle != null) ...[
                          TankFaultBanner(session: session),
                          const SizedBox(height: 8),
                        ],
                        Expanded(
                          child: TankHero(session: session, ready: ready),
                        ),
                      ],
                    ),
                  ),
                ),
                PumpControls(
                  session: session,
                  ready: ready,
                  linked: linked,
                  statusLine: _statusLine(session, ready),
                  onStart: () => _setPump(true),
                  onStop: () {
                    _setPump(false);
                  },
                  onConnect: () {
                    Haptics.play(Haptic.tap);
                    session.connectSelected();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
