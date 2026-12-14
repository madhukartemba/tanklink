import 'package:material_ui/material_ui.dart';

import '../../ble/pump_session.dart';
import '../../ble/tanklink_uuids.dart';
import '../../diag/report_builder.dart';
import '../add_pump_screen.dart';
import '../report_problem_screen.dart';
import '../starter_settings_screen.dart';
import '../wiring/wiring_guide_screen.dart';
import 'home_notices.dart';

/// Everything the home screen has to tell the user about the selected pump,
/// as notices for [HomeNoticeList]. [ready]: signed in and loaded; [linked]:
/// signed in and connected.
List<HomeNotice> homeNotices(
  BuildContext context,
  PumpSession session, {
  required bool ready,
  required bool linked,
}) {
  final notices = <HomeNotice>[];

  final news = session.pumpNotice;
  if (ready && news != null) {
    notices.add(
      HomeNotice(
        id: 'news',
        priority: NoticePriority.news,
        tone: NoticeTone.info,
        icon: Icons.info_outline_rounded,
        title: news.title,
        detail: news.detail,
        onDismiss: session.dismissNotice,
      ),
    );
  }

  if (linked && session.pumpUpdatingElsewhere) {
    notices.add(
      _updating(context, session, session.wifiStatus?.availableSize ?? 0),
    );
  }

  if (session.connectFailed && !session.connecting && !session.connected) {
    final status = session.status;
    notices.add(
      HomeNotice(
        id: 'connect',
        priority: NoticePriority.connect,
        tone: NoticeTone.neutral,
        icon: Icons.bluetooth_disabled_rounded,
        title: status,
        actions: (context, fg) => [
          if (session.authRejected)
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AddPumpScreen()),
              ),
              child: const Text('Add again'),
            )
          else
            _reportButton(
              context,
              fg,
              ReportProblem(
                kind: 'connect',
                title: 'Connection problem: $status',
                seenAt: DateTime.now(),
              ),
            ),
        ],
      ),
    );
  }

  if (linked && session.protocolMismatch) {
    notices.add(
      HomeNotice(
        id: 'mismatch',
        priority: NoticePriority.mismatch,
        tone: NoticeTone.error,
        icon: Icons.system_update_rounded,
        title: session.pumpNeedsNewerApp ? 'Update the app' : 'Update the pump',
        detail: session.pumpNeedsNewerApp
            ? 'This pump runs newer firmware than this app understands. '
                  'Update the app to control it.'
            : 'This pump runs older firmware. Update the pump to control it.',
      ),
    );
  }

  // Still "Not configured", as on a new pump: start does nothing to the motor.
  if (ready &&
      session.settingsLoaded &&
      session.starterType == TankLinkUuids.starterNone) {
    notices.add(
      HomeNotice(
        id: 'starter',
        priority: NoticePriority.starter,
        tone: NoticeTone.setup,
        icon: Icons.electrical_services_outlined,
        title: 'Not connected to a motor yet',
        detail: 'Wire TankLink to your starter, then set the starter type.',
        actions: (context, fg) => [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: fg),
            onPressed: () => openWiringGuide(context),
            child: const Text('Wiring guide'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: fg),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const StarterSettingsScreen(),
              ),
            ),
            child: const Text('Set starter'),
          ),
        ],
      ),
    );
  }

  final interruption = session.fillInterruption;
  if (ready && interruption != null) {
    notices.add(
      _interrupted(context, interruption, session.dismissFillInterruption),
    );
  }

  // The clock forgot the time when its power went off: the coin cell is flat
  // or missing (light code 8). It happens again at every power cut.
  if (ready && session.clockLostPower && !session.clockLostDismissed) {
    notices.add(
      HomeNotice(
        id: 'clock',
        priority: NoticePriority.clock,
        tone: NoticeTone.warning,
        icon: Icons.battery_alert_rounded,
        title: 'Clock battery flat',
        detail:
            'The pump forgot the time when its power went off. '
            'Replace the CR2032 cell on its clock module.',
        onDismiss: session.dismissClockLost,
      ),
    );
  }

  final pumpError = session.pumpErrorTitle;
  if (ready && pumpError != null) {
    final code = session.pumpLastError;
    notices.add(
      HomeNotice(
        // A new error starts closed.
        id: 'pump-error-$code',
        priority: NoticePriority.pumpError,
        tone: NoticeTone.error,
        icon: Icons.error_outline_rounded,
        title: pumpError,
        detail: session.pumpErrorDetail,
        code: code,
        onDismiss: session.clearPumpError,
        dismissTooltip: 'Clear error',
        actions: (context, fg) => [
          _reportButton(
            context,
            fg,
            ReportProblem(
              kind: 'pump-err',
              code: code,
              title: 'Pump error $code: $pumpError',
              detail: session.pumpErrorDetail,
            ),
          ),
        ],
      ),
    );
  }

  final tankFault = session.tankFaultTitle;
  if (ready && tankFault != null) {
    final code = session.tankFault;
    notices.add(
      HomeNotice(
        id: 'tank-fault-$code',
        priority: NoticePriority.tankFault,
        tone: NoticeTone.error,
        icon: Icons.sensors_off_outlined,
        title: tankFault,
        detail: session.tankFaultDetail,
        code: code,
        actions: (context, fg) => [
          _reportButton(
            context,
            fg,
            ReportProblem(
              kind: 'tank-err',
              code: code,
              title: 'Tank sensor code $code: $tankFault',
              detail: session.tankFaultDetail,
            ),
          ),
        ],
      ),
    );
  }

  return notices;
}

Widget _reportButton(BuildContext context, Color fg, ReportProblem problem) =>
    TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: fg,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      onPressed: () => openReportScreen(context, problem),
      icon: const Icon(Icons.bug_report_outlined, size: 18),
      label: const Text('Report'),
    );

/// The pump is installing an update that this phone didn't start (the pump
/// downloading one itself, or another phone sending it). [total]: the
/// update's size in bytes when known, for the progress bar.
HomeNotice _updating(BuildContext context, PumpSession session, int total) {
  final writing = session.otaState == TankLinkUuids.otaStWriting;
  final progress = writing && total > 0 && session.otaOffset > 0
      ? (session.otaOffset / total).clamp(0.0, 1.0)
      : null;
  final step = switch (session.otaState) {
    TankLinkUuids.otaStVerifyOk => 'Checking the update…',
    TankLinkUuids.otaStRebooting => 'Restarting…',
    _ when writing && progress != null =>
      'Installing… ${(progress * 100).round()}%',
    _ => 'Downloading the update…',
  };
  return HomeNotice(
    id: 'updating',
    priority: NoticePriority.updating,
    tone: NoticeTone.progress,
    icon: Icons.system_update_alt_rounded,
    title: 'Pump is updating itself',
    detail:
        '$step Starting the pump is paused until it finishes. '
        'Please keep it powered.',
    extra: LinearProgressIndicator(
      value: progress,
      minHeight: 6,
      borderRadius: BorderRadius.circular(6),
    ),
  );
}

/// A fill was cut short. The pump does not restart on its own.
HomeNotice _interrupted(
  BuildContext context,
  FillInterruption event,
  Future<void> Function() onDismiss,
) {
  final title = switch (event.reason) {
    TankLinkUuids.interruptBrownout => 'Fill stopped by a power dip',
    TankLinkUuids.interruptRestarted => 'Fill stopped by a pump restart',
    _ => 'Fill stopped by a power cut',
  };

  String when(DateTime t) {
    final time = TimeOfDay.fromDateTime(t).format(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(DateTime(t.year, t.month, t.day)).inDays;
    if (diff == 0) return time;
    if (diff == 1) return 'yesterday $time';
    return '${t.day}/${t.month} $time';
  }

  final mins = (event.ranSec / 60).round();
  final ran = event.ranSec < 60
      ? 'The pump ran for under a minute'
      : 'The pump ran for about $mins min';
  final stopped = event.lastSeenRunningAt;
  final back = event.backAt;
  final detail = [
    stopped != null ? '$ran and stopped around ${when(stopped)}.' : '$ran.',
    if (back != null) 'Power came back at ${when(back)}.',
    if (event.reason == TankLinkUuids.interruptBrownout)
      'Its supply dropped too low, maybe when the motor started.',
    'It did not restart on its own.',
  ].join(' ');

  return HomeNotice(
    id: 'interrupted',
    priority: NoticePriority.interrupted,
    tone: NoticeTone.warning,
    icon: Icons.power_off_rounded,
    title: title,
    detail: detail,
    onDismiss: () => onDismiss(),
    actions: (context, fg) => [
      _reportButton(
        context,
        fg,
        ReportProblem(
          kind: 'interrupt',
          code: event.reason,
          title: title,
          detail: detail,
          seenAt: event.backAt,
        ),
      ),
    ],
  );
}
