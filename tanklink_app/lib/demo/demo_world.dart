import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/pump_session.dart';
import '../ble/tanklink_uuids.dart';
import 'ble/demo_ble.dart';
import 'sim/pump_sim.dart';
import 'sim/sim_bytes.dart';
import 'sim/tank_sensor_sim.dart';
import 'wifi/demo_wifi.dart';

/// Everything the demo app pretends: pumps, tank sensors, the water in the
/// tanks and the radio between them. It ticks twice a second, is saved to a
/// file, and starts from a few ready-made pumps (see [_seed]).
class DemoWorld extends ChangeNotifier {
  DemoWorld._(this._file);

  static late DemoWorld instance;

  final File _file;
  final pumps = <PumpSim>[];
  final tanks = <TankSensorSim>[];

  /// Pumps out of the phone's Bluetooth range (Wi-Fi still reaches them).
  final far = <String>{};

  /// Water speed, in percent of a tank per minute.
  double fillPerMin = 12;
  double usePerMin = 1;

  /// The pretend Bluetooth (one per process, see [DemoBle.world]).
  static final ble = DemoBle();
  final _servers = <PumpSim, DemoWifiServer>{};
  Timer? _tick;
  Timer? _saveTimer;
  DateTime _last = DateTime.now();

  /// Loads the saved world, or makes the starting one (and pairs this phone
  /// with its pumps). Call before the app starts. [dir] is where it is saved
  /// (default: the app's support folder).
  static Future<DemoWorld> open({Directory? dir}) async {
    dir ??= await getApplicationSupportDirectory();
    final w = DemoWorld._(File('${dir.path}/demo_world.json'));
    instance = w;
    if (await w._file.exists()) {
      w._load(jsonDecode(await w._file.readAsString()) as Map<String, dynamic>);
    } else {
      await w._seed();
    }
    for (var i = 0; i < w.pumps.length; i++) {
      w._wire(w.pumps[i], i);
    }
    return w;
  }

  /// Stop the clock and the Wi-Fi servers (tests).
  Future<void> stop() async {
    _tick?.cancel();
    _saveTimer?.cancel();
    for (final s in _servers.values) {
      await s.close();
    }
    _servers.clear();
  }

  /// Power everything up and start the clock.
  void start() {
    for (final p in pumps) {
      p.boot();
    }
    var stagger = 2;
    for (final t in tanks) {
      t.nextSend = DateTime.now().add(Duration(seconds: stagger));
      stagger += 2;
    }
    _last = DateTime.now();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => _step());
  }

  void _wire(PumpSim p, int index) {
    p.loopbackIp = '127.0.0.${2 + index}';
    p.onChanged = changed;
    p.onRestarted = (_) => changed();
    p.onWifiChanged = (ip) => unawaited(_setServer(p, ip));
    p.onSensorMode = (mac, mode) {
      // Someone trying a float mode in the app has that wired at the tank.
      // The DEMO tab can still wire it otherwise.
      final t = tanks.where((t) => sameBytes(t.id, mac)).firstOrNull;
      if (t == null) return;
      t.pin2 = switch (mode) {
        TankLinkUuids.sensorModeEmpty => Pin2.emptyFloat,
        TankLinkUuids.sensorModeTwo => Pin2.secondTank,
        TankLinkUuids.sensorModeFlow => Pin2.flow,
        _ => Pin2.none,
      };
      if (t.updateFloats() && t.key != null) t.nextSend = DateTime.now();
      changed();
    };
  }

  Future<void> _setServer(PumpSim p, String? ip) async {
    final old = _servers.remove(p);
    await old?.close();
    if (ip == null) return;
    try {
      _servers[p] = await DemoWifiServer.start(p, ip);
    } on SocketException catch (e) {
      debugPrint('Demo Wi-Fi for ${p.advName} not started: $e');
    }
  }

  // ---- Radio range ----

  bool pumpInRange(PumpSim p) => !far.contains(p.remoteId);
  int pumpRssi(PumpSim p) => pumpInRange(p) ? -58 : -110;

  PumpSim? pumpOf(TankSensorSim t) =>
      pumps.where((p) => hexOf(p.deviceId) == t.pumpId).firstOrNull;

  // ---- The clock ----

  void _step() {
    final now = DateTime.now();
    final dt = now.difference(_last).inMilliseconds / 1000;
    _last = now;

    for (final t in tanks) {
      t.levelA = (t.levelA - usePerMin * dt / 60).clamp(0, 100);
      if (t.pin2 == Pin2.secondTank) {
        t.levelB = (t.levelB - usePerMin * dt / 60).clamp(0, 100);
      }
    }
    for (final t in tanks) {
      t.inflow = false;
    }
    for (final p in pumps) {
      final target = p.fillTarget;
      if (target == null) continue;
      final t = tanks.where((t) => sameBytes(t.id, target.$1)).firstOrNull;
      if (t == null) continue;
      final add = fillPerMin * dt / 60;
      if (target.$2 == 1 && t.pin2 == Pin2.secondTank) {
        t.levelB = (t.levelB + add).clamp(0, 100);
      } else {
        t.levelA = (t.levelA + add).clamp(0, 100);
        t.inflow = true;
      }
    }
    for (final t in tanks) {
      // A float or the flow paddle that moves wakes the tank: it reports at
      // once.
      if (t.updateFloats() && t.key != null) t.nextSend = now;
      _tankStep(t, now);
    }
    for (final p in pumps) {
      p.poll();
    }
    ble.checkLinks();
    notifyListeners();
  }

  void _tankStep(TankSensorSim t, DateTime now) {
    if (t.pairing) {
      if (!now.isBefore(t.nextPairTry)) _tryPair(t, now);
      return;
    }
    if (t.pairingUntil != null) {
      // The minute ran out with no pump taking it.
      t
        ..pairingUntil = null
        ..fault = TankLinkUuids.tankErrPairTimeout;
      changed();
    }
    if (t.key == null || now.isBefore(t.nextSend)) return;
    t.seq++;
    final pump = pumpOf(t);
    final beat = t.outOfRange || pump == null ? null : pump.onTankStatus(t, t.flags);
    if (beat != null) {
      t
        ..beatSec = beat
        ..misses = 0;
      if (t.fault == TankLinkUuids.tankErrNoAck) t.fault = 0;
    } else if (++t.misses >= 3) {
      t.fault = TankLinkUuids.tankErrNoAck;
    }
    t
      ..clearButtonFlag()
      ..nextSend = now.add(Duration(seconds: t.beatSec));
    changed();
  }

  void _tryPair(TankSensorSim t, DateTime now) {
    t.nextPairTry = now.add(const Duration(seconds: 3));
    if (t.outOfRange) return;
    for (final p in pumps) {
      if (!p.tankPairingOpen) continue;
      final key = randomBytes(16);
      t.seq++;
      if (p.onTankPair(t, key, t.flags)) {
        t
          ..key = key
          ..pumpId = hexOf(p.deviceId)
          ..pairingUntil = null
          ..fault = 0
          ..misses = 0
          // The extra STATUS right after pairing.
          ..nextSend = now.add(const Duration(seconds: 1));
        changed();
        return;
      }
    }
  }

  // ---- Panel actions ----

  /// Tank button held 3 s: it tells its old pump it left, then pairs.
  void tankHold(TankSensorSim t) {
    final old = pumpOf(t);
    final key = t.key;
    if (old != null && key != null && !t.outOfRange) old.onTankUnpair(t, key);
    t
      ..key = null
      ..pumpId = null
      ..fault = 0
      ..holdButton();
    changed();
  }

  void tankPress(TankSensorSim t) {
    t.pressButton();
    changed();
  }

  void setFar(PumpSim p, bool isFar) {
    if (isFar) {
      far.add(p.remoteId);
    } else {
      far.remove(p.remoteId);
    }
    ble.checkLinks();
    changed();
  }

  void addSpareSensor() {
    final id = _newId(0x30);
    tanks.add(
      TankSensorSim(
        id: id,
        label: 'New sensor ${hexOf(id.sublist(4)).toUpperCase()}',
        levelA: 50,
      ),
    );
    changed();
  }

  /// Back to the starting world: this phone's saved pumps too. The app
  /// must start again afterwards.
  static Future<void> reset() async {
    final w = instance;
    await w.stop();
    if (await w._file.exists()) await w._file.delete();
    await const FlutterSecureStorage().deleteAll();
    await (await SharedPreferences.getInstance()).clear();
  }

  // ---- Saving ----

  /// Something changed: refresh the panel, save soon.
  void changed() {
    notifyListeners();
    _saveTimer ??= Timer(const Duration(seconds: 1), () {
      _saveTimer = null;
      unawaited(_file.writeAsString(jsonEncode(_toJson())));
    });
  }

  Map<String, dynamic> _toJson() => {
    'pumps': [for (final p in pumps) p.toJson()],
    'tanks': [for (final t in tanks) t.toJson()],
    'far': [...far],
    'fill': fillPerMin,
    'use': usePerMin,
    'internet': [for (final p in pumps) p.internetUp],
  };

  void _load(Map<String, dynamic> j) {
    pumps.addAll([
      for (final p in j['pumps'] as List) PumpSim.fromJson(p as Map<String, dynamic>),
    ]);
    tanks.addAll([
      for (final t in j['tanks'] as List)
        TankSensorSim.fromJson(t as Map<String, dynamic>),
    ]);
    far.addAll((j['far'] as List).cast<String>());
    fillPerMin = (j['fill'] as num).toDouble();
    usePerMin = (j['use'] as num).toDouble();
    final internet = (j['internet'] as List).cast<bool>();
    for (var i = 0; i < pumps.length; i++) {
      pumps[i].internetUp = internet[i];
    }
  }

  // ---- The starting world ----

  static final _rand = Random();

  /// A device id like an ESP32's: Espressif's prefix, then random bytes.
  static Uint8List _newId(int kind) => Uint8List.fromList([
    0x34,
    0x85,
    0x18,
    kind,
    _rand.nextInt(256),
    _rand.nextInt(256),
  ]);

  Future<void> _seed() async {
    final saved = <SavedPump>[];

    // "Home": everything set up, on Wi-Fi, with an update waiting.
    final roof = TankSensorSim(
      id: _newId(0x20),
      label: 'Roof tank sensor',
      levelA: 55,
      pin2: Pin2.emptyFloat,
      battery: 82,
      fw: [0, 8, 1],
      rssiBase: -86,
    );
    final garden = TankSensorSim(
      id: _newId(0x21),
      label: 'Garden sensor (two tanks)',
      levelA: 40,
      levelB: 85,
      pin2: Pin2.secondTank,
      battery: 64,
      rssiBase: -97,
    );
    final home = PumpSim(deviceId: _newId(0x10), fw: [0, 35, 2])
      ..name = 'Home'
      ..starterType = TankLinkUuids.starterTwoButton
      ..wifiSsid = 'Home WiFi'
      ..wifiPass = 'demo-pass'
      ..flowDlpm = 250
      ..priceCenti = 800;
    home.seedSensor(roof, TankLinkUuids.sensorModeEmpty);
    home.seedSensor(garden, TankLinkUuids.sensorModeTwo);
    home.slots[0]!.name = 'Roof';
    home.slots[1]!.name = 'Garden A';
    home.slots[2]!.name = 'Garden B';
    home.slots[1]!.autoOff = 20;
    home.schedules = [(true, 6, 30, 0), (false, 18, 0, 1)];
    home.autoFillSlot = 0;
    _seedHistory(home, slots: [0, 0, 0, 1, 2]);
    _seedBattery(home, 0, 82);
    _seedBattery(home, 1, 64);

    // "Farm": Bluetooth only, the starter not set yet, a flat clock battery
    // and a sensor running low.
    final farmTank = TankSensorSim(
      id: _newId(0x22),
      label: 'Farm tank sensor',
      levelA: 30,
      battery: 18,
      rssiBase: -92,
    );
    final farm = PumpSim(deviceId: _newId(0x11), fw: [0, 36, 0], rtcBatteryOk: false)
      ..name = 'Farm';
    farm.seedSensor(farmTank, TankLinkUuids.sensorModeOff);
    farm.slots[0]!.name = 'Farm tank';
    _seedHistory(farm, slots: [0]);
    _seedBattery(farm, 0, 18);

    // A new pump, still in its box: try "Add pump" with it.
    final fresh = PumpSim(deviceId: _newId(0x12), fw: [0, 36, 0]);

    // A sensor nobody has paired yet: try "Add tank sensor" with it.
    final spare = TankSensorSim(id: _newId(0x23), label: 'Spare sensor', levelA: 70);

    // "Flats": a flow sensor on both tanks, so the pump sees where the valve
    // sends the water.
    final upper = TankSensorSim(
      id: _newId(0x24),
      label: 'Upper tank sensor',
      levelA: 45,
      pin2: Pin2.flow,
      battery: 91,
      rssiBase: -84,
    );
    final lower = TankSensorSim(
      id: _newId(0x25),
      label: 'Lower tank sensor',
      levelA: 70,
      pin2: Pin2.flow,
      battery: 88,
      rssiBase: -90,
    );
    final flats = PumpSim(deviceId: _newId(0x13), fw: [0, 36, 0])
      ..name = 'Flats'
      ..starterType = TankLinkUuids.starterSinglePhase
      ..flowDlpm = 300;
    flats.seedSensor(upper, TankLinkUuids.sensorModeFlow);
    flats.seedSensor(lower, TankLinkUuids.sensorModeFlow);
    flats.slots[0]!.name = 'Upper';
    flats.slots[1]!.name = 'Lower';
    flats.autoFillSlot = 0;
    _seedHistory(flats, slots: [0, 1]);
    _seedBattery(flats, 0, 91);
    _seedBattery(flats, 1, 88);

    for (final p in [home, farm, flats]) {
      final token = randomBytes(16);
      p.phones[0] = token;
      saved.add(
        SavedPump(
          remoteId: p.remoteId,
          deviceIdHex: hexOf(p.deviceId),
          token: token,
          name: p.name,
          lastIp: p == home ? '127.0.0.2' : null,
        ),
      );
    }
    pumps.addAll([home, farm, fresh, flats]);
    tanks.addAll([roof, garden, farmTank, spare, upper, lower]);

    await saveSavedPumps(saved);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_pump_id', home.remoteId);
    await _file.writeAsString(jsonEncode(_toJson()));
  }

  /// About two weeks of fills.
  static void _seedHistory(PumpSim p, {required List<int> slots}) {
    final now = DateTime.now();
    for (var d = 1; d <= 14; d++) {
      for (var k = 0; k < 2; k++) {
        final start = DateTime(now.year, now.month, now.day - d, k == 0 ? 6 : 18, 30)
            .add(Duration(minutes: _rand.nextInt(40)));
        final ran = 240 + _rand.nextInt(900);
        final full = _rand.nextInt(4) != 0;
        p.history.add(
          SimFill(
            localSeconds(start),
            ran,
            slots[_rand.nextInt(slots.length)],
            k == 0 ? TankLinkUuids.causeSchedule : TankLinkUuids.causeApp,
            full ? TankLinkUuids.causeTankFull : TankLinkUuids.causeApp,
          ),
        );
      }
    }
    p.history.sort((a, b) => b.startedLocal.compareTo(a.startedLocal));
  }

  static void _seedBattery(PumpSim p, int node, int pct) {
    final today = localDay(DateTime.now());
    p.batteryLog[node] = [
      for (var d = 13; d >= 1; d--)
        (today - d, (pct + d ~/ 2).clamp(0, 100), (pct + d ~/ 2 + 3).clamp(0, 100)),
    ];
  }
}
