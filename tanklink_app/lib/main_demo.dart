import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';

import 'demo/demo_panel.dart';
import 'demo/demo_world.dart';
import 'main.dart';
import 'util/demo_mode.dart';

/// TankLink Demo: the real app on pretend pumps and tank sensors, for
/// testing without hardware. Build it with
/// `flutter build apk --release -t lib/main_demo.dart` (installs next to
/// TankLink as "TankLink Demo"). The pumps follow the firmware's rules; the
/// "DEMO" tab at the screen's edge does what you'd do at the pump and tanks.
void main() => runTankLink(
  title: 'TankLink Demo',
  setUp: () async {
    isDemoApp = true;
    final world = await DemoWorld.open();
    FlutterBluePlusPlatform.instance = DemoWorld.ble;
    world.start();
  },
  overlay: (context, child) =>
      DemoOverlay(world: DemoWorld.instance, child: child!),
);
