import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../link/wifi_link.dart';

/// Longest error text shown in a snackbar or the update sheet. Platform
/// errors can run to a screenful; the full text stays in the app log, which
/// "Report a problem" sends.
const _errorMax = 140;

/// An error as one plain sentence for a snackbar or a dialog: the first line,
/// cut to [_errorMax] characters. The app's own errors are [StateError]s whose
/// message is already written for the user.
String errorMessage(Object e) {
  final text = _plain(e).trim().split('\n').first.trim();
  if (text.length <= _errorMax) return text;
  return '${text.substring(0, _errorMax - 1).trimRight()}…';
}

String _plain(Object e) {
  if (e is StateError) return e.message;
  if (e is TimeoutException) {
    return 'The pump didn’t answer in time. Try again.';
  }
  if (e is WifiRequestError) {
    return switch (e.status) {
      1 => 'This phone isn’t signed in to the pump. Reconnect and try again.',
      4 => 'The pump is out of room for that.',
      _ => 'The pump didn’t accept that right now. Try again.',
    };
  }
  if (e is FlutterBluePlusException) {
    final s = '$e';
    if (s.contains('WRITE_NOT_PERMITTED') || s.contains('READ_NOT_PERMITTED')) {
      return 'This phone isn’t signed in to the pump. Reconnect and try again.';
    }
    if (s.contains('INSUFFICIENT_RESOURCES')) {
      return 'The pump is out of room for that.';
    }
    return 'The pump didn’t accept that, or the link dropped. Try again.';
  }
  return '$e'.replaceFirst(RegExp(r'^(Exception|Bad state): '), '');
}

/// Names for the pump and tank light codes. Keep in step with docs/ERROR_CODES.md.
class WarnText {
  const WarnText(this.code, this.name, this.detail);

  final int code;
  final String name;
  final String detail;
}

class TankLinkErrors {
  static const pump = <WarnText>[
    WarnText(
      1,
      'Tank is full',
      'The tank is full, so the pump will not start.',
    ),
    WarnText(
      2,
      'Tank link not working',
      'The pump cannot talk to the tank sensor. Check its wiring.',
    ),
    WarnText(
      3,
      'Tank out of range',
      'The pump has not heard from the tank sensor recently. Check its power and distance.',
    ),
    WarnText(
      4,
      'Pump start blocked',
      'The pump is busy with an update or setup. Wait a moment and try again.',
    ),
    WarnText(5, 'Pump not set up', 'Set up this pump in the app first.'),
    WarnText(
      6,
      'Clock wire problem',
      'The pump could not start the wire to its clock chip. Check the clock wiring.',
    ),
    WarnText(
      7,
      'Clock chip missing',
      'The pump cannot find its clock chip. Check that it is fitted and wired.',
    ),
    WarnText(
      8,
      'Clock lost the time',
      'The clock chip lost power, so its coin cell (CR2032) is likely flat. '
          'The app sets the time again when it connects; replace the cell so it '
          'keeps the time through power cuts.',
    ),
    WarnText(
      9,
      'Clock chip not answering',
      'The clock chip stopped answering. Check its wiring and power.',
    ),
  ];

  static const tank = <WarnText>[
    WarnText(
      1,
      'Tank not set up',
      'The tank was pressed but is not connected to a pump yet. '
          'Start setup on the pump, then hold the tank button for about 3 seconds.',
    ),
    WarnText(
      2,
      'Tank radio problem',
      'The tank’s radio did not start. Check its wiring and power.',
    ),
    WarnText(
      3,
      'Pump not answering',
      'The tank sent a message but the pump did not reply. '
          'Check the distance and power, and make sure this tank is still set up with this pump.',
    ),
    WarnText(
      4,
      'Setup cancelled',
      'The tank button was pressed once during setup to cancel.',
    ),
    WarnText(
      5,
      'Setup timed out',
      'The pump did not confirm setup in time. Start setup again and hold the tank button for 3 seconds.',
    ),
    WarnText(
      6,
      'Tank battery sense failed',
      'The tank cannot read its battery. Check the battery wiring.',
    ),
    WarnText(
      7,
      'Update failed',
      'A firmware update to the tank stopped or was refused. It keeps its '
          'old firmware. Tap the tank button and try the update again.',
    ),
  ];

  /// Start refusals and flow sensor stops that have no light code, so they
  /// are not on the "Warnings and lights" screen.
  static const pumpNotices = <WarnText>[
    WarnText(
      11,
      'Tank may be full',
      'The tank was full when it last reported and hasn’t reported since, so '
          'schedules wait. Start from the app, or hold the pump button twice, '
          'to fill anyway.',
    ),
    WarnText(
      12,
      'No water reached the tank',
      'The pump stopped so it doesn’t run dry: the flow sensor saw no water '
          'in time. Check the water source, the pump’s prime and the valve. If '
          'the water just takes longer to arrive, give it more time in Tank '
          'sensors.',
    ),
    WarnText(
      13,
      'Water stopped arriving',
      'The pump stopped so it doesn’t run dry: water reached the tank, then '
          'stopped. Check the water source and the pipe.',
    ),
    WarnText(
      14,
      'Water went to another tank',
      'A schedule or auto-fill was for one tank, but the flow sensors saw the '
          'water go to another, so the pump stopped. Set the valve to the tank '
          'it was for.',
    ),
    WarnText(
      15,
      'Water arriving with the pump off',
      'A flow sensor sees water while the pump is off. If the pump had just '
          'stopped, TankLink sent Stop again: check the motor is off. '
          'Otherwise the motor was started at the panel, another supply is '
          'filling the tank, the flow sensor is stuck, or the sensor’s second '
          'input is wired to a float, not a flow sensor.',
    ),
  ];

  static WarnText? _of(List<WarnText> list, int code) {
    for (final e in list) {
      if (e.code == code) return e;
    }
    return null;
  }

  static String? pumpTitle(int code) =>
      (_of(pump, code) ?? _of(pumpNotices, code))?.name;
  static String? pumpDetail(int code) =>
      (_of(pump, code) ?? _of(pumpNotices, code))?.detail;
  static String? tankTitle(int code) => _of(tank, code)?.name;
  static String? tankDetail(int code) => _of(tank, code)?.detail;
}
