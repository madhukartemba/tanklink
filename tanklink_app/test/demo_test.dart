// The demo app's pretend pumps, checked against the app's own code: every
// payload goes through the app's parsers, the Wi-Fi server through the app's
// Wi-Fi link, and the whole thing through the app's PumpSession.

import 'dart:io';

import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tanklink/ble/protocol.dart';
import 'package:tanklink/ble/pump_session.dart';
import 'package:tanklink/ble/tanklink_uuids.dart';
import 'package:tanklink/demo/demo_panel.dart';
import 'package:tanklink/demo/demo_world.dart';
import 'package:tanklink/demo/sim/pump_sim.dart';
import 'package:tanklink/demo/sim/sim_bytes.dart';
import 'package:tanklink/demo/sim/tank_sensor_sim.dart';
import 'package:tanklink/link/pump_link.dart';
import 'package:tanklink/main.dart';
import 'package:tanklink/util/app_prefs.dart';
import 'package:tanklink/link/wifi_link.dart';

/// A signed-in session on [p], collecting what it is told.
(SimSession, List<(int, List<int>)>) signIn(PumpSim p) {
  final notes = <(int, List<int>)>[];
  final s = SimSession(
    wifi: false,
    onNotify: (chr, v) => notes.add((chr, v)),
    onDrop: () {},
  );
  p.openSession(s);
  expect(p.write(s, Chr.auth, authResponse(p.phones[0]!, s.nonce)), ApiStatus.ok);
  return (s, notes);
}

List<int> readOk(PumpSim p, SimSession s, int chr) {
  final (status, bytes) = p.read(s, chr);
  expect(status, ApiStatus.ok, reason: 'read 0x${chr.toRadixString(16)}');
  return bytes;
}

/// The tank's next update reaches its pump.
void send(PumpSim p, TankSensorSim t) {
  t.updateFloats();
  t.seq++;
  expect(p.onTankStatus(t, t.flags), isNotNull);
}

/// The Android side isn't here: links, alerts and the home widget answer
/// nothing.
void stubAndroid() {
  for (final name in [
    'com.tanklink/link',
    'tanklink/alerts',
    'com.tanklink/glance',
    'com.tanklink/haptics',
  ]) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late DemoWorld world;
  late PumpSim home;
  late TankSensorSim roof;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'welcome_seen': true});
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('tanklink_demo');
    world = await DemoWorld.open(dir: dir);
    home = world.pumps[0];
    roof = world.tanks[0];
    for (final p in world.pumps) {
      p.boot();
    }
  });

  tearDown(() async {
    await world.stop();
    for (final p in world.pumps) {
      p.powerCut();
    }
    await dir.delete(recursive: true);
  });

  test('every read parses with the app\'s parsers', () {
    final (s, _) = signIn(home);
    for (final t in world.tanks.take(2)) {
      send(home, t);
    }

    final info = PumpInfo.parse(readOk(home, s, Chr.info));
    expect(info.deviceIdHex, hexOf(home.deviceId));
    expect(info.firmware, '0.35.2');
    expect(info.protoMajor, TankLinkUuids.protoMajor);
    expect(info.paired, isTrue);

    final settings = PumpSettings.parse(readOk(home, s, Chr.settings))!;
    expect(settings.name, 'Home');
    expect(settings.starterType, TankLinkUuids.starterTwoButton);

    final tank = TankStatus.parse(readOk(home, s, Chr.tank))!;
    expect(tank.bound, isTrue);
    expect(tank.online, isTrue);
    expect(tank.tankIdHex, hexOf(roof.id));
    expect(tank.batteryPct, 82);

    final list = TankList.parse(readOk(home, s, Chr.tanks))!;
    expect(list.slots.map((t) => t.name), ['Roof', 'Garden A', 'Garden B']);

    final sensors = TankSensor.parseList(readOk(home, s, Chr.sensors))!;
    expect(sensors, hasLength(2));
    expect(sensors.every((x) => x.online), isTrue);

    final sched = ScheduleState.parse(readOk(home, s, Chr.sched))!;
    expect(sched.clockValid, isTrue);
    expect(sched.schedules, hasLength(2));

    final history = HistoryPage.parse(readOk(home, s, Chr.history))!;
    expect(history.total, greaterThan(5));
    expect(history.fills, isNotEmpty);

    expect(parseBatteryLog(readOk(home, s, Chr.battery)), isNotNull);
    expect(parseAlertLog(readOk(home, s, Chr.alertLog)), isEmpty);
    expect(BuzzerConfig.parse(readOk(home, s, Chr.buzzer)), isNotNull);
    expect(AutoFillInfo.parse(readOk(home, s, Chr.autoFill))!.slot, 0);
    expect(WifiStatus.parse(readOk(home, s, Chr.wifi))!.ssid, 'Home WiFi');
    expect(readOk(home, s, Chr.alertKey), hasLength(16));
  });

  test('signed out, only the public reads answer', () {
    final s = SimSession(wifi: false, onNotify: (_, _) {}, onDrop: () {});
    home.openSession(s);
    expect(home.read(s, Chr.tank).$1, ApiStatus.notAuth);
    expect(home.write(s, Chr.cmd, [1]), ApiStatus.notAuth);
    expect(home.read(s, Chr.info).$1, ApiStatus.ok);
    expect(home.write(s, Chr.auth, List.filled(16, 0)), ApiStatus.notAuth);
  });

  test('a fill runs until the tank is full, then the pump stops', () {
    final (s, notes) = signIn(home);
    send(home, roof);
    expect(home.write(s, Chr.cmd, [1]), ApiStatus.ok);
    expect(home.on, isTrue);
    expect(home.fillTarget, isNull); // the pipe fills first
    home.onSince = home.onSince!.subtract(const Duration(seconds: PumpSim.primeDelaySec));
    expect(home.fillTarget?.$1, roof.id);

    roof.levelA = 99;
    send(home, roof);
    expect(home.on, isFalse);
    expect(notes.where((n) => n.$1 == Chr.state).last.$2, [0]);
    final tank = TankStatus.parse(readOk(home, s, Chr.tank))!;
    expect(tank.pumpLastError, TankLinkUuids.pumpErrNone);

    // Full now: a start is refused with "tank full".
    expect(home.write(s, Chr.cmd, [1]), ApiStatus.ok);
    expect(home.on, isFalse);
    expect(
      TankStatus.parse(readOk(home, s, Chr.tank))!.pumpLastError,
      TankLinkUuids.pumpErrTankFull,
    );
  });

  group('flow sensor on every tank', () {
    late PumpSim flats;
    late TankSensorSim upper, lower;

    setUp(() {
      flats = world.pumps[3];
      upper = world.tanks[4];
      lower = world.tanks[5];
      send(flats, upper);
      send(flats, lower);
    });

    /// The pipe has filled: water reaches the tank the valve points at.
    void waterArrives(TankSensorSim t) {
      flats.onSince = flats.onSince!.subtract(
        const Duration(seconds: PumpSim.primeDelaySec),
      );
      t.inflow = true;
      send(flats, t);
      flats.poll();
    }

    FillRecord lastFill(SimSession s) =>
        HistoryPage.parse(readOk(flats, s, Chr.history))!.fills.first;

    test('the sensors read as flow sensors and the pump detects the tank', () {
      final (s, _) = signIn(flats);
      final sensors = TankSensor.parseList(readOk(flats, s, Chr.sensors))!;
      expect(sensors.map((x) => x.mode), [
        TankLinkUuids.sensorModeFlow,
        TankLinkUuids.sensorModeFlow,
      ]);
      expect(sensors.any((x) => x.flowing), isFalse);
      expect(flats.flowDetect, isTrue);
      final settings = PumpSettings.parse(readOk(flats, s, Chr.settings))!;
      expect(settings.dryRunCheck, isTrue);
      expect(settings.flowPrimeSec, TankLinkUuids.flowPrimeDefaultSec);
      expect(settings.flowLastArrivalSec, isNull);
    });

    test('a start follows the water to the tank the valve points at', () {
      final (s, _) = signIn(flats);
      expect(flats.active, 0);
      flats.valveSlot = 1;
      expect(flats.write(s, Chr.cmd, [1]), ApiStatus.ok);
      expect(flats.on, isTrue);
      waterArrives(lower);
      expect(flats.active, 1, reason: 'the pump selects the tank filling up');
      final settings = PumpSettings.parse(readOk(flats, s, Chr.settings))!;
      expect(settings.flowLastArrivalSec, PumpSim.primeDelaySec);

      lower.levelA = 99;
      send(flats, lower);
      expect(flats.on, isFalse);
      expect(lastFill(s).slot, 1);
      expect(lastFill(s).stoppedBy, TankLinkUuids.causeTankFull);
    });

    test('the selected tank full does not block a start: the valve decides', () {
      final (s, _) = signIn(flats);
      upper.levelA = 99;
      send(flats, upper);
      flats.valveSlot = 1;
      expect(flats.write(s, Chr.cmd, [1]), ApiStatus.ok);
      expect(flats.on, isTrue);
      send(flats, upper); // the full tank it went past reports again
      expect(flats.on, isTrue);

      // Every tank full: refused.
      expect(flats.write(s, Chr.cmd, [0]), ApiStatus.ok);
      lower.levelA = 99;
      send(flats, lower);
      expect(flats.write(s, Chr.cmd, [1]), ApiStatus.ok);
      expect(flats.on, isFalse);
      expect(
        TankStatus.parse(readOk(flats, s, Chr.tank))!.pumpLastError,
        TankLinkUuids.pumpErrTankFull,
      );
    });

    test('an automatic fill that overflows another tank stops at once', () {
      final (s, _) = signIn(flats);
      readOk(flats, s, Chr.alertKey); // alerts need a key
      lower.levelA = 99;
      send(flats, lower);
      flats.valveSlot = 1;
      flats.setPump(true, TankLinkUuids.causeSchedule);
      expect(flats.on, isTrue);
      waterArrives(lower);
      expect(flats.on, isFalse);
      expect(lastFill(s).stoppedBy, TankLinkUuids.causeWrongTank);
      expect(
        TankStatus.parse(readOk(flats, s, Chr.tank))!.pumpLastError,
        TankLinkUuids.pumpErrWrongTank,
      );
      final alert = parseAlertLog(readOk(flats, s, Chr.alertLog)).first;
      expect(alert.type, TankLinkUuids.alertWrongTank);
      expect(alert.arg, 0 | 1 << 3, reason: 'meant for slot 0, went to 1');
      expect(flats.active, 1, reason: 'selects where the valve points');
    });

    test('no water within the time allowed: the pump stops (dry run)', () {
      final (s, _) = signIn(flats);
      readOk(flats, s, Chr.alertKey);
      flats.sourceDry = true;
      expect(flats.write(s, Chr.cmd, [1]), ApiStatus.ok);
      expect(flats.on, isTrue);
      flats.onSince = flats.onSince!.subtract(
        const Duration(seconds: TankLinkUuids.flowPrimeDefaultSec),
      );
      flats.poll();
      expect(flats.on, isFalse);
      expect(lastFill(s).stoppedBy, TankLinkUuids.causeNoFlow);
      expect(
        TankStatus.parse(readOk(flats, s, Chr.tank))!.pumpLastError,
        TankLinkUuids.pumpErrNoWater,
      );
      expect(
        parseAlertLog(readOk(flats, s, Chr.alertLog)).first.type,
        TankLinkUuids.alertNoWater,
      );
    });

    test('once the pump follows the water, that tank\'s float stops it', () {
      final (s, _) = signIn(flats);
      upper.levelA = 99;
      send(flats, upper);
      flats.valveSlot = 1;
      expect(flats.write(s, Chr.cmd, [1]), ApiStatus.ok);
      waterArrives(lower);
      expect(flats.active, 1);
      // Its paddle stops closing, then its float says full.
      lower
        ..inflow = false
        ..levelA = 99;
      send(flats, lower);
      expect(flats.on, isFalse);
      expect(lastFill(s).stoppedBy, TankLinkUuids.causeTankFull);
    });

    test('the no-water check stays on with a flow sensor on every tank', () {
      final (s, _) = signIn(flats);
      final off = PumpSettings.encodeFlowCheck(dryRun: false, primeSec: 60);
      expect(flats.write(s, Chr.cmd, off), ApiStatus.ok);
      flats.sourceDry = true;
      expect(flats.write(s, Chr.cmd, [1]), ApiStatus.ok);
      flats.onSince = flats.onSince!.subtract(const Duration(seconds: 60));
      flats.poll();
      expect(flats.on, isFalse);
      expect(lastFill(s).stoppedBy, TankLinkUuids.causeNoFlow);
    });

    test('Cmd 0xB2 sets the checks and refuses a time out of range', () {
      final (s, _) = signIn(flats);
      final cmd = PumpSettings.encodeFlowCheck(dryRun: false, primeSec: 300);
      expect(flats.write(s, Chr.cmd, cmd), ApiStatus.ok);
      final settings = PumpSettings.parse(readOk(flats, s, Chr.settings))!;
      expect(settings.dryRunCheck, isFalse);
      expect(settings.flowPrimeSec, 300);
      final bad = PumpSettings.encodeFlowCheck(dryRun: true, primeSec: 5);
      expect(flats.write(s, Chr.cmd, bad), ApiStatus.refused);
    });
  });

  test('the app\'s Wi-Fi link signs in and runs the pump', () async {
    // The pump joins "Home WiFi" a few seconds after boot.
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    expect(home.wifiConnected, isTrue);
    send(home, roof);

    final link = await WifiLink.connect('127.0.0.2');
    addTearDown(link.close);
    expect(PumpInfo.parse(link.info).deviceIdHex, hexOf(home.deviceId));
    await link.signIn(home.phones[0]!);

    final state = link.notifications(Chr.state).first;
    await link.write(Chr.cmd, [1]);
    expect(await state.timeout(const Duration(seconds: 2)), [1]);
    expect(await link.read(Chr.state), [1]);
    expect(TankStatus.parse(await link.read(Chr.tank))!.online, isTrue);

    await link.write(Chr.cmd, [0]);
    expect(home.on, isFalse);
  });

  test('a wrong token is refused over Wi-Fi and the link closes', () async {
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    final link = await WifiLink.connect('127.0.0.2');
    addTearDown(link.close);
    await expectLater(link.signIn(List.filled(16, 7)), throwsA(anything));
    expect(await link.closed.timeout(const Duration(seconds: 2)), isNotEmpty);
  });

  test('the app connects to the demo pumps over Bluetooth and Wi-Fi', () async {
    stubAndroid();
    FlutterBluePlusPlatform.instance = DemoWorld.ble;
    final session = PumpSession();
    addTearDown(session.dispose);

    // Farm has no Wi-Fi: Bluetooth.
    SharedPreferences.setMockInitialValues({
      'welcome_seen': true,
      'selected_pump_id': world.pumps[1].remoteId,
    });
    await session.init();
    expect(session.authed, isTrue, reason: session.status);
    expect(session.link, LinkKind.bluetooth);
    expect(session.firmware, '0.36.0');

    await session.setPump(true);
    expect(world.pumps[1].on, isTrue);
    await session.setPump(false);
    expect(world.pumps[1].on, isFalse);
    await session.disconnect();

    // Home is on Wi-Fi once it has joined.
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    final switching = session.selectPump(session.pumps.first);
    // Home has something to show before the old link is even dropped.
    expect(session.connecting, isTrue);
    expect(session.selected!.name, 'Home');
    await switching;
    expect(session.authed, isTrue, reason: session.status);
    expect(session.link, LinkKind.wifi);
    expect(session.selected!.name, 'Home');
    await session.disconnect();
  });

  test('first set-up: add the new pump, set its starter, pair a sensor', () async {
    stubAndroid();
    FlutterBluePlusPlatform.instance = DemoWorld.ble;
    world.start(); // the tanks' radios run on the world's clock
    final fresh = world.pumps[2];
    final spare = world.tanks[3];
    expect(fresh.paired, isFalse);

    final session = PumpSession();
    addTearDown(session.dispose);
    SharedPreferences.setMockInitialValues({'welcome_seen': true});
    FlutterSecureStorage.setMockInitialValues({});
    await session.init(); // no pumps yet

    // A new pump takes phones for its first minute after power on.
    await session.startScan(timeout: const Duration(seconds: 2));
    final found = session.scanResults.firstWhere(
      (r) => r.device.remoteId.str == fresh.remoteId,
    );
    await session.claimDevice(found.device);
    expect(session.ready, isTrue, reason: session.status);
    expect(fresh.paired, isTrue);
    expect(session.starterType, TankLinkUuids.starterNone);
    expect(session.tankBound, isFalse);

    // Step 1: the starter.
    await session.setStarterConfig(
      type: TankLinkUuids.starterTwoButton,
      pulseMs: 500,
    );
    expect(fresh.starterType, TankLinkUuids.starterTwoButton);

    // Step 2: the tank sensor (its button held 3 s).
    await session.startTankPair();
    world.tankHold(spare);
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!session.tankBound && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(session.tankBound, isTrue);
    expect(spare.pumpId, hexOf(fresh.deviceId));
    expect(session.tankPairing, isFalse);
    await session.disconnect();
  });

  testWidgets('the demo panel opens and lays out on a phone screen', (t) async {
    // A phone's height; a little wider than most, because the test font
    // draws every letter as a full square and the home bar's "TankLink" would
    // not fit.
    t.view
      ..physicalSize = const Size(1320, 2340)
      ..devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    // The app as main_demo.dart starts it, with no saved pumps so it stays
    // on "Add a pump" (this test is about the panel).
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await AppPrefs.load();
    await t.pumpWidget(
      TankLinkApp(
        prefs: prefs,
        title: 'TankLink Demo',
        overlay: (context, child) => DemoOverlay(world: world, child: child!),
      ),
    );
    await t.pump();
    await t.tap(find.text('DEMO'));
    await t.pump();
    expect(find.text('Demo controls'), findsOneWidget);

    // The power switch works from the panel.
    await t.scrollUntilVisible(find.text('Cut the power').first, 200);
    await t.tap(find.text('Cut the power').first);
    await t.pump();
    expect(world.pumps.where((p) => !p.powered), hasLength(1));
    expect(find.text('Power back on'), findsOneWidget);

    // Every card builds without overflowing.
    await t.scrollUntilVisible(find.text('Start over'), 300);
    await world.stop();
  });
}
