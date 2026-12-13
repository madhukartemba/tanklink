import 'help_button.dart';

/// Text for the ⓘ buttons. What it says about the pump must match the
/// firmware: auto-off and schedules in `pump_control.c`, auto-fill in
/// `pump_autofill.c`, the starter in `relay_control.c`.
abstract final class Help {
  static const autoOff = HelpTopic(
    title: 'Auto-off',
    lines: [
      'A safety limit. The pump stops after running this long, however it '
          'was started, even if the tank never reports full.',
      'It catches a stuck float, a sensor that is out of range, or a source '
          'that has run dry. It can’t be turned off.',
      'Set it a little longer than a fill from empty takes. Each tank has '
          'its own.',
      'If auto-off stops an auto-fill, auto-fill pauses until the tank is '
          'full again.',
    ],
  );

  static const pressLength = HelpTopic(
    title: 'Press length',
    lines: [
      'How long TankLink holds the starter’s Start or Stop button down each '
          'time. The default is 1 s.',
      'If the motor doesn’t start, or stops again as soon as the press ends, '
          'make it longer.',
      'After a change, turn the pump on and off once from the app while you '
          'watch the motor.',
    ],
  );

  static const fillWhichTank = HelpTopic(
    title: 'Which tank fills',
    lines: [
      'The pump fills one tank at a time. A valve or lever on the pipe '
          'decides where the water goes, and the app can’t move it.',
      'Pick the tank the lever is set to. Only that tank’s float stops the '
          'pump when it is full.',
      'If they don’t match, the tank being filled can overflow until '
          'auto-off stops the pump.',
      'A schedule switches to its own tank at its time, so set the lever '
          'before then.',
      'With a flow sensor on every tank you don’t pick: the pump fills '
          'whichever tank the water reaches. A schedule or auto-fill still '
          'fills its own tank, and stops if the water goes to another one.',
    ],
  );

  static const dryRun = HelpTopic(
    title: 'Flow sensors',
    lines: [
      'A flow sensor is a paddle at the tank’s inlet. It tells the pump when '
          'water is arriving.',
      'Stop if no water arrives: if no water reaches the tank in the time '
          'you set, or it stops arriving during a fill, the pump stops so it '
          'doesn’t run dry. Auto-fill then waits until the tank is full again.',
      'Set the time a little longer than the water takes to reach the tank '
          'after a start. The app shows how long the last fill took.',
      'With a flow sensor on every tank this is always on: the pump finds '
          'the tank by its water, so it won’t fill a tank it can’t see.',
      'The pump also stops if the water reaches a full tank, or if a '
          'schedule or auto-fill’s water goes to another tank. If water keeps '
          'arriving after the pump stopped, it sends Stop again and alerts '
          'you.',
    ],
  );

  static const secondFloat = HelpTopic(
    title: 'Second float',
    lines: [
      'Each tank sensor has two float inputs. The first float sits at the top '
          'of the tank and always means full.',
      'Almost empty: the second float sits low in the same tank. The app then '
          'shows full, half full or almost empty, and auto-fill waits until '
          'the water is below it, then fills to the top.',
      'Two tanks: the second float is the full float of another tank, so one '
          'sensor watches two tanks.',
      'Flow sensor: the second input is a flow paddle on the tank’s inlet. '
          'The pump sees when water arrives and stops if it doesn’t (see '
          'Flow sensors on the Tank sensors page).',
      'Off: the second input isn’t used.',
    ],
  );

  static const schedulesOrAutoFill = HelpTopic(
    title: 'Schedules or auto-fill?',
    lines: [
      'Schedules start the pump at set times every day. Use them when water '
          'comes at known hours.',
      'Auto-fill starts the pump whenever the tank runs low, only at the '
          'times you allow if you set any. It needs a tank sensor.',
      'You can use both. Either way a fill stops when the tank is full or at '
          'auto-off, and a tank that is already full doesn’t start.',
    ],
  );

  static const autoFillGap = HelpTopic(
    title: 'Wait between fills',
    lines: [
      'After the pump stops, for any reason, auto-fill waits at least this '
          'long before it starts the pump again.',
      'It stops a float that sits right at the water line from starting the '
          'pump again and again.',
      'Schedules, the app and the pump’s button don’t wait.',
    ],
  );
}
