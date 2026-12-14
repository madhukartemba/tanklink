import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../ble/protocol.dart';
import '../../ble/tanklink_uuids.dart';
import 'sim_bytes.dart';
import 'tank_sensor_sim.dart';

part 'pump_api.dart';

/// Characteristic ids: the third byte of each UUID, as the Wi-Fi transport
/// names them.
abstract final class Chr {
  static const info = 0x02;
  static const pair = 0x03;
  static const auth = 0x04;
  static const state = 0x05;
  static const cmd = 0x06;
  static const settings = 0x07;
  static const otaCtrl = 0x08;
  static const otaData = 0x09;
  static const otaStatus = 0x0a;
  static const tank = 0x0b;
  static const sched = 0x0c;
  static const tanks = 0x0d;
  static const sensors = 0x0e;
  static const history = 0x0f;
  static const battery = 0x10;
  static const wifi = 0x11;
  static const alertKey = 0x12;
  static const alertLog = 0x13;
  static const buzzer = 0x14;
  static const autoFill = 0x15;

  static const all = [
    info, pair, auth, state, cmd, settings, otaCtrl, otaData, otaStatus, tank,
    sched, tanks, sensors, history, battery, wifi, alertKey, alertLog, buzzer,
    autoFill,
  ];
}

/// Answers to a read or write, numbered as the Wi-Fi transport does.
abstract final class ApiStatus {
  static const ok = 0;
  static const notAuth = 1;
  static const len = 2;
  static const refused = 3;
  static const noMem = 4;
}

/// One connection to the pump: a Bluetooth link or a Wi-Fi client.
class SimSession {
  SimSession({required this.wifi, required this.onNotify, required this.onDrop});

  final bool wifi;
  final void Function(int chr, List<int> value) onNotify;

  /// The pump hangs up on this connection.
  final void Function() onDrop;

  bool authed = false;
  int phone = -1;
  Uint8List nonce = randomBytes(16);
  Uint8List? authNonce;
  int historyStart = 0;
  int wifiPage = 0xFF;

  void signOut() {
    authed = false;
    phone = -1;
    authNonce = null;
  }
}

/// A paired tank sensor as the pump keeps it, and what its radio last said.
class SimNode {
  SimNode(this.mac, this.key);

  final Uint8List mac;
  Uint8List key;
  int mode = TankLinkUuids.sensorModeOff;

  Uint8List get token => otaToken(key);

  // Last reading saved for after a restart (tl_tank/last<N>).
  int? savedFlags;
  int savedRxLocal = 0;
  int savedBat = 0;
  List<int> savedFw = const [0, 0, 0];
  int savedRssi = 0;

  // Radio state, lost on a restart.
  bool heard = false;
  bool wasOnline = false;
  bool seqKnown = false;
  bool freshSinceBoot = false;
  bool bootFlagsKnown = false;
  int bootFlags = 0;
  DateTime? lastRx;
  int flags = 0;
  int bat = 0;
  List<int> fw = const [0, 0, 0];
  int hwRev = 0;
  int fault = 0;
  int rssi = 0;
  int snr = 0;
  int beatSec = 0;
  int lastSeq = 0;

  void resetRadio() {
    heard = wasOnline = seqKnown = freshSinceBoot = bootFlagsKnown = false;
    bootFlags = flags = bat = hwRev = fault = rssi = snr = beatSec = lastSeq = 0;
    lastRx = null;
    fw = const [0, 0, 0];
  }

  Map<String, dynamic> toJson() => {
    'mac': hexOf(mac),
    'key': hexOf(key),
    'mode': mode,
    'savedFlags': savedFlags,
    'savedRx': savedRxLocal,
    'savedBat': savedBat,
    'savedFw': savedFw,
    'savedRssi': savedRssi,
  };

  static SimNode fromJson(Map<String, dynamic> j) =>
      SimNode(unhex(j['mac'] as String), unhex(j['key'] as String))
        ..mode = j['mode'] as int
        ..savedFlags = j['savedFlags'] as int?
        ..savedRxLocal = j['savedRx'] as int
        ..savedBat = j['savedBat'] as int
        ..savedFw = (j['savedFw'] as List).cast<int>()
        ..savedRssi = j['savedRssi'] as int;
}

/// A tank slot (pump_tanks).
class SimSlot {
  SimSlot({required this.node, required this.sensor, required this.autoOff, this.name = ''});

  int node; // sensor index, nodeNone = no sensor
  int sensor; // 0 = input 1, 1 = input 2
  int autoOff;
  String name;

  Map<String, dynamic> toJson() =>
      {'node': node, 'sensor': sensor, 'autoOff': autoOff, 'name': name};

  static SimSlot fromJson(Map<String, dynamic> j) => SimSlot(
    node: j['node'] as int,
    sensor: j['sensor'] as int,
    autoOff: j['autoOff'] as int,
    name: j['name'] as String,
  );
}

class SimFill {
  SimFill(this.startedLocal, this.ranSec, this.slot, this.startedBy, this.stoppedBy);

  final int startedLocal;
  final int ranSec;
  final int slot;
  final int startedBy;
  final int stoppedBy;

  List<int> toJson() => [startedLocal, ranSec, slot, startedBy, stoppedBy];
  static SimFill fromJson(List<dynamic> j) =>
      SimFill(j[0] as int, j[1] as int, j[2] as int, j[3] as int, j[4] as int);
}

class SimAlert {
  SimAlert(this.seq, this.type, this.arg, this.tag, this.raisedAt, this.hold);

  final int seq;
  final int type;
  final int arg;
  final List<int> tag;
  final DateTime raisedAt;
  final Duration hold;
}

/// A daily time window (auto-fill times).
class SimWindow {
  SimWindow(this.enabled, this.days, this.start, this.end);

  final bool enabled;
  final int days; // bit 0 = Monday
  final int start; // minutes of the day
  final int end;

  bool openAt(DateTime now) {
    final t = now.hour * 60 + now.minute;
    final wd = weekday0(now);
    final yd = (wd + 6) % 7;
    bool on(int d) => (days >> d) & 1 == 1;
    if (start < end) return on(wd) && t >= start && t < end;
    return (on(wd) && t >= start) || (on(yd) && t < end);
  }

  int? minutesUntil(DateTime now) {
    final t = now.hour * 60 + now.minute;
    final wd = weekday0(now);
    for (var d = 0; d <= 7; d++) {
      if ((days >> ((wd + d) % 7)) & 1 == 0) continue;
      final at = d * 1440 + start;
      if (at > t) return at - t;
    }
    return null;
  }

  List<int> toJson() => [enabled ? 1 : 0, days, start, end];
  static SimWindow fromJson(List<dynamic> j) =>
      SimWindow(j[0] == 1, j[1] as int, j[2] as int, j[3] as int);
}

bool windowValid(int days, int sh, int sm, int eh, int em) =>
    days & 0x7f != 0 &&
    days & ~0x7f == 0 &&
    sh < 24 &&
    sm < 60 &&
    eh < 24 &&
    em < 60 &&
    (sh != eh || sm != em);

/// A sound the pump made, for the demo panel.
class SimBeep {
  SimBeep(this.event, this.sound, this.at);

  /// The buzzer event (TankLinkUuids.buzzEvent*), or null for a preview.
  final int? event;
  final int sound;
  final DateTime at;
}

/// A fill cut short by a power cut, until dismissed (pump_runlog).
class SimInterrupt {
  SimInterrupt(this.reason, this.startedLocal, this.lastSeenLocal, this.backLocal, this.ranSec);

  final int reason;
  final int startedLocal;
  final int lastSeenLocal;
  int backLocal;
  final int ranSec;

  List<int> toJson() => [reason, startedLocal, lastSeenLocal, backLocal, ranSec];
  static SimInterrupt fromJson(List<dynamic> j) =>
      SimInterrupt(j[0] as int, j[1] as int, j[2] as int, j[3] as int, j[4] as int);
}

/// A Wi-Fi network the demo pump can see.
class SimNetwork {
  const SimNetwork(this.ssid, this.rssi, this.auth, {this.rejects = false});

  final String ssid;
  final int rssi;

  /// 0 open, 1 secured, 2 not supported (Enterprise).
  final int auth;

  /// Every password is wrong (to try "wrong password").
  final bool rejects;
}

const simNetworks = [
  SimNetwork('Home WiFi', -52, 1),
  SimNetwork('Cafe', -67, 0),
  SimNetwork('Neighbour', -78, 1, rejects: true),
  SimNetwork('Office', -81, 2),
];

/// A pretend pump. It follows the pump firmware (`pump_node/main`): the
/// same start checks, stops, tank slots, auto-fill, schedules, alerts,
/// pairing and updates, and answers every characteristic with the bytes the
/// firmware sends. Bluetooth and Wi-Fi reach it through [SimSession]s.
class PumpSim {
  PumpSim({
    required this.deviceId,
    required List<int> fw,
    this.rtcBatteryOk = true,
  }) : fw = [...fw];

  static const nodeMax = TankLinkUuids.sensorMax;
  static const slotMax = TankLinkUuids.tankSlotMax;
  static const nodeNone = 0xFF;
  static const autoFillNone = 0xFF;
  static const phonesMax = 8;
  static const autoOffDefault = 30;

  final Uint8List deviceId;
  List<int> fw;
  final int hwRev = 1;

  /// The world: save, refresh the panel, re-advertise, start or stop the
  /// Wi-Fi server, check the internet.
  void Function() onChanged = () {};
  void Function(PumpSim) onRestarted = (_) {};

  /// Called when the pump's Wi-Fi address changes (null = no Wi-Fi).
  void Function(String? ip) onWifiChanged = (_) {};

  /// The app set a sensor's float mode (the demo world rewires the pretend
  /// tank to match).
  void Function(Uint8List mac, int mode) onSensorMode = (_, _) {};

  /// The address the world gave this pump for its Wi-Fi server.
  String loopbackIp = '127.0.0.2';

  // ---- Saved ("NVS") ----
  final phones = List<Uint8List?>.filled(phonesMax, null);
  int led = 70;
  int starterType = TankLinkUuids.starterNone;
  int pulseMs = TankLinkUuids.relayPulseMsDefault;
  bool autoUpdate = true;
  String name = '';
  int tankBeatSec = TankLinkUuids.tankUpdateDefaultSec;
  int flowDlpm = 0;
  int watts = 750;
  int priceCenti = 0;
  List<int> currency = [...utf8.encode('₹'), 0];

  final nodes = List<SimNode?>.filled(nodeMax, null);
  final slots = List<SimSlot?>.filled(slotMax, null);
  int active = 0;
  int autoFillSlot = autoFillNone;
  List<(bool, int, int, int)> schedules = []; // enabled, hour, minute, slot

  final history = <SimFill>[]; // newest first, up to 200
  final batteryLog = <int, List<(int, int, int)>>{}; // node → (day, min, max)

  int buzzFlags = 0x01 | 0x04;
  int buzzEvents = ((1 << 14) - 1) & ~(1 << 10);
  List<int> buzzSounds = [0, 2, 0, 5, 3, 4, 2, 3, 8, 7, 1, 0, 0, 3];
  int quietStart = 22 * 60;
  int quietEnd = 7 * 60;

  int afFlags = 0;
  int afGap = 15;
  List<SimWindow> afWindows = [];

  // Flow sensor checks (pump_flow, tl_flow/cfg).
  int flowFlags = TankLinkUuids.flowDryRun;
  int flowPrimeSec = TankLinkUuids.flowPrimeDefaultSec;

  String? wifiSsid;
  String? wifiPass;

  Uint8List? alertKey;
  int alertSeq = 0;

  SimInterrupt? interrupt;
  int utcOffsetMin = 330;

  /// The pump's clock battery; flat = the time is lost with the power.
  bool rtcBatteryOk;

  // ---- Running ("RAM") ----
  final _ota = _OtaRun();
  final _upd = _UpdateRun();
  final _wifi = _WifiRun();

  /// The pump's own session, for an update it downloads itself.
  late final SimSession _localSession = SimSession(
    wifi: true,
    onNotify: (_, _) {},
    onDrop: () {},
  )..authed = true;

  /// Demo setting: the pump's Wi-Fi reaches the internet (update checks).
  bool internetUp = true;

  /// The clock chip holds a time it can trust (lost with a flat battery
  /// and a power cut, back once the app sets the time).
  bool rtcTrusted = true;

  bool powered = true;
  bool rebooting = false;
  DateTime bootAt = DateTime.now();
  int bootId = randomU32();
  final sessions = <SimSession>[];

  bool on = false;
  DateTime? onSince;
  int fillStartedLocal = 0;
  int fillStartedBy = 0;
  int lastError = 0;
  int heldSched = -1;
  final _fired = <int, int>{}; // schedule index → local day it fired

  DateTime? pairUntil;
  DateTime? tankPairUntil;
  final blocks = <String>{}; // ota, pairing, reset

  bool clockValid = true;
  Duration clockSkew = Duration.zero;
  bool clockLostPower = false;

  // Auto-fill run state.
  int _afSlot = autoFillNone;
  bool _afArmed = false;
  bool _afPaused = false;
  DateTime? _afLastStop;
  bool _afArmReq = false;
  int afState = TankLinkUuids.afStateOff;
  int afWait = 0xFFFF;
  (int, int, int)? _afSent;

  // Alerts.
  SimAlert? currentAlert;
  final alertLog = <SimAlert>[];
  DateTime? _offlineAlertAt;
  final _batteryAlertAt = <int, DateTime>{};

  /// The last sound, for the demo panel.
  SimBeep? lastBeep;

  // ---- Clock ----

  DateTime? get localNow => clockValid ? DateTime.now().add(clockSkew) : null;

  int get localSecondsNow {
    final now = localNow;
    return now == null ? 0 : localSeconds(now);
  }

  Duration get uptime => DateTime.now().difference(bootAt);

  // ---- Identity ----

  String get serial => hexOf(deviceId.sublist(4)).toUpperCase();
  String get advName => '${TankLinkUuids.deviceNamePrefix}$serial';
  String get remoteId => [
    for (final b in deviceId) b.toRadixString(16).padLeft(2, '0').toUpperCase(),
  ].join(':');
  bool get paired => phones.any((p) => p != null);
  bool get pairingOpen =>
      pairUntil != null && DateTime.now().isBefore(pairUntil!);
  bool get tankPairingOpen =>
      tankPairUntil != null && DateTime.now().isBefore(tankPairUntil!);
  bool get advertising => powered && !rebooting;

  /// Manufacturer data under 0xFFFF: state byte, then seq type arg tag[4].
  List<int> get advData {
    var state = 0;
    if (pairingOpen) state |= TankLinkUuids.advStateClaimable;
    if (paired) state |= TankLinkUuids.advStatePaired;
    final a = currentAlert;
    if (alertKey != null && a != null) {
      state |= TankLinkUuids.advStateAlert;
      return [state, a.seq, a.type, a.arg, ...a.tag];
    }
    return [state, 0, 0, 0, 0, 0, 0, 0];
  }

  int get runSeconds =>
      on && onSince != null ? DateTime.now().difference(onSince!).inSeconds : 0;

  /// Demo world: the starter's contactor is stuck closed, so the motor runs
  /// whatever the pump says.
  bool starterStuck = false;

  /// The motor really turns only when TankLink is wired to a starter.
  bool get motorRunning =>
      powered && (on || starterStuck) && starterType != TankLinkUuids.starterNone;

  /// Demo world: where the valve or lever sends the water (a slot), or null
  /// when it follows the selected tank (a person always sets it to match).
  int? valveSlot;

  /// Demo world: the pump's water source is empty, so no water arrives.
  bool sourceDry = false;

  /// Demo world: seconds after the motor starts before water reaches the tank.
  static const primeDelaySec = 8;

  /// The tank the running motor fills: the valve's slot's sensor and input.
  /// Nothing while the pipe fills after a start, or with the source dry.
  (Uint8List, int)? get fillTarget {
    if (!motorRunning || sourceDry || (on && runSeconds < primeDelaySec)) {
      return null;
    }
    final v = valveSlot;
    final s = slots[v != null && v < slotMax && slots[v] != null ? v : active];
    if (s == null || s.node == nodeNone) return null;
    final n = nodes[s.node];
    return n == null ? null : (n.mac, s.sensor);
  }

  // ---- Saving ----

  void _save() => onChanged();

  Map<String, dynamic> toJson() => {
    'deviceId': hexOf(deviceId),
    'fw': fw,
    'phones': [for (final p in phones) p == null ? null : hexOf(p)],
    'led': led,
    'starter': starterType,
    'pulse': pulseMs,
    'autoUpdate': autoUpdate,
    'name': name,
    'beat': tankBeatSec,
    'flow': flowDlpm,
    'watts': watts,
    'price': priceCenti,
    'currency': currency,
    'nodes': [for (final n in nodes) n?.toJson()],
    'slots': [for (final s in slots) s?.toJson()],
    'active': active,
    'autoFill': autoFillSlot,
    'sched': [for (final s in schedules) [s.$1 ? 1 : 0, s.$2, s.$3, s.$4]],
    'history': [for (final f in history) f.toJson()],
    'battery': {
      for (final e in batteryLog.entries)
        '${e.key}': [for (final d in e.value) [d.$1, d.$2, d.$3]],
    },
    'buzz': [buzzFlags, buzzEvents, ...buzzSounds, quietStart, quietEnd],
    'af': [afFlags, afGap, for (final w in afWindows) w.toJson()],
    'flowCheck': [flowFlags, flowPrimeSec],
    'wifiSsid': wifiSsid,
    'wifiPass': wifiPass,
    'alertKey': alertKey == null ? null : hexOf(alertKey!),
    'alertSeq': alertSeq,
    'interrupt': interrupt?.toJson(),
    'utcOff': utcOffsetMin,
    'rtcOk': rtcBatteryOk,
  };

  static PumpSim fromJson(Map<String, dynamic> j) {
    final p = PumpSim(
      deviceId: unhex(j['deviceId'] as String),
      fw: (j['fw'] as List).cast<int>(),
      rtcBatteryOk: j['rtcOk'] as bool,
    );
    final phones = j['phones'] as List;
    for (var i = 0; i < phonesMax; i++) {
      p.phones[i] = phones[i] == null ? null : unhex(phones[i] as String);
    }
    p
      ..led = j['led'] as int
      ..starterType = j['starter'] as int
      ..pulseMs = j['pulse'] as int
      ..autoUpdate = j['autoUpdate'] as bool
      ..name = j['name'] as String
      ..tankBeatSec = j['beat'] as int
      ..flowDlpm = j['flow'] as int
      ..watts = j['watts'] as int
      ..priceCenti = j['price'] as int
      ..currency = (j['currency'] as List).cast<int>()
      ..active = j['active'] as int
      ..autoFillSlot = j['autoFill'] as int
      ..wifiSsid = j['wifiSsid'] as String?
      ..wifiPass = j['wifiPass'] as String?
      ..alertKey = j['alertKey'] == null ? null : unhex(j['alertKey'] as String)
      ..alertSeq = j['alertSeq'] as int
      ..interrupt = j['interrupt'] == null
          ? null
          : SimInterrupt.fromJson(j['interrupt'] as List)
      ..utcOffsetMin = j['utcOff'] as int;
    final nodes = j['nodes'] as List;
    for (var i = 0; i < nodeMax; i++) {
      p.nodes[i] = nodes[i] == null
          ? null
          : SimNode.fromJson(nodes[i] as Map<String, dynamic>);
    }
    final slots = j['slots'] as List;
    for (var i = 0; i < slotMax; i++) {
      p.slots[i] = slots[i] == null
          ? null
          : SimSlot.fromJson(slots[i] as Map<String, dynamic>);
    }
    p.schedules = [
      for (final s in j['sched'] as List)
        (s[0] == 1, s[1] as int, s[2] as int, s[3] as int),
    ];
    p.history.addAll([
      for (final f in j['history'] as List) SimFill.fromJson(f as List),
    ]);
    (j['battery'] as Map<String, dynamic>).forEach((k, v) {
      p.batteryLog[int.parse(k)] = [
        for (final d in v as List) (d[0] as int, d[1] as int, d[2] as int),
      ];
    });
    final b = (j['buzz'] as List).cast<int>();
    p
      ..buzzFlags = b[0]
      ..buzzEvents = b[1]
      ..buzzSounds = b.sublist(2, 16)
      ..quietStart = b[16]
      ..quietEnd = b[17];
    final af = j['af'] as List;
    p
      ..afFlags = af[0] as int
      ..afGap = af[1] as int
      ..afWindows = [
        for (final w in af.skip(2)) SimWindow.fromJson(w as List),
      ];
    // Missing from a world saved before flow sensors: the defaults, as the
    // firmware does without tl_flow/cfg.
    final flow = (j['flowCheck'] as List?)?.cast<int>();
    if (flow != null) {
      p
        ..flowFlags = flow[0]
        ..flowPrimeSec = flow[1];
    }
    return p;
  }

  // ---- Start-up, restarts and power ----

  /// Start-up after power-on or a restart: the RAM state is fresh, saved
  /// settings stay. [cutWhileRunning] is the fill a power cut interrupted.
  void boot({SimInterrupt? cutWhileRunning, bool fromPowerCut = false}) {
    powered = true;
    rebooting = false;
    bootAt = DateTime.now();
    bootId = randomU32();
    on = false;
    onSince = null;
    lastError = 0;
    heldSched = -1;
    _fired.clear();
    pairUntil = null;
    tankPairUntil = null;
    blocks.clear();
    currentAlert = null;
    alertLog.clear();
    _offlineAlertAt = null;
    _batteryAlertAt.clear();
    _afSlot = autoFillNone;
    _afArmed = _afPaused = _afArmReq = false;
    _afLastStop = null;
    _afSent = null;
    _resetOta();
    _resetUpdate();
    _resetWifi();
    // A flat clock battery loses the time with the power: no time until the
    // app sends it, and the light shows "clock lost" (pump_clock.c).
    clockLostPower = fromPowerCut && !rtcBatteryOk;
    if (clockLostPower) {
      clockValid = false;
      rtcTrusted = false;
      lastError = TankLinkUuids.pumpErrRtcLost;
    }
    _normalize();
    // A schedule due in this very minute already had its chance.
    final now = localNow;
    if (now != null) {
      for (var i = 0; i < schedules.length; i++) {
        if (schedules[i].$2 == now.hour && schedules[i].$3 == now.minute) {
          _fired[i] = localDay(now);
        }
      }
    }
    for (var n = 0; n < nodeMax; n++) {
      nodes[n]?.resetRadio();
      _restoreLast(n);
    }
    if (cutWhileRunning != null) {
      cutWhileRunning.backLocal = localSecondsNow;
      interrupt = cutWhileRunning;
      _addFill(
        SimFill(
          cutWhileRunning.startedLocal,
          cutWhileRunning.ranSec,
          active,
          TankLinkUuids.causeUnknown,
          TankLinkUuids.causePower,
        ),
      );
    }
    if (!paired) pairUntil = DateTime.now().add(const Duration(minutes: 1));
    _buzz(TankLinkUuids.buzzEventPowerUp);
    if (cutWhileRunning != null) {
      _raiseAlert(
        TankLinkUuids.alertPowerCut,
        _fillArg(active, cutWhileRunning.ranSec),
      );
    }
    if (wifiSsid != null) _wifiConnect();
    _save();
  }

  /// The power goes off: everything stops, connections drop.
  void powerCut() {
    if (!powered) return;
    SimInterrupt? cut;
    if (on) {
      cut = SimInterrupt(
        TankLinkUuids.interruptPowerLost,
        fillStartedLocal,
        localSecondsNow,
        0,
        runSeconds,
      );
    }
    _cutWhileRunning = cut;
    powered = false;
    on = false;
    onSince = null;
    _wifi.timer?.cancel();
    _dropAll();
    onWifiChanged(null);
    _save();
  }

  SimInterrupt? _cutWhileRunning;

  void powerOn() {
    if (powered) return;
    boot(cutWhileRunning: _cutWhileRunning, fromPowerCut: true);
    _cutWhileRunning = null;
    onRestarted(this);
  }

  /// A software restart (after an update or a factory reset): connections
  /// drop and the pump is back a few seconds later.
  void restart() {
    rebooting = true;
    _dropAll();
    onWifiChanged(null);
    onChanged();
    Timer(const Duration(seconds: 3), () {
      if (!powered) return;
      boot();
      onRestarted(this);
    });
  }

  void _dropAll() {
    for (final s in [...sessions]) {
      _drop(s);
    }
  }

  /// Hang up on [s]: the transport closes its link.
  void _drop(SimSession s) {
    closeSession(s);
    s.onDrop();
  }

  // ---- The button ----

  /// Held 1 s and released while off: start. Pressed while on: stop.
  void buttonStartStop() {
    if (!powered || rebooting) return;
    if (on) {
      if (pairingOpen) {
        _exitPairing();
        return;
      }
      _buzz(TankLinkUuids.buzzEventButton);
      setPump(false, TankLinkUuids.causeButton, beep: false);
      return;
    }
    if (updateInProgress) return;
    if (pairingOpen) {
      if (paired) _exitPairing();
      return;
    }
    if (!paired) {
      _setError(TankLinkUuids.pumpErrNotPaired);
      return;
    }
    final blocker = _startBlocker(false, TankLinkUuids.causeButton);
    if (blocker == TankLinkUuids.pumpErrTankUnconfirmed &&
        !_confirmWindowOpen) {
      // Amber: a second hold within 10 s starts anyway.
      _buzz(TankLinkUuids.buzzEventDenied);
      _confirmUntil = DateTime.now().add(const Duration(seconds: 10));
      return;
    }
    _buzz(
      blocker == TankLinkUuids.pumpErrNone ||
              blocker == TankLinkUuids.pumpErrTankUnconfirmed
          ? TankLinkUuids.buzzEventButton
          : TankLinkUuids.buzzEventDenied,
    );
    if (_confirmWindowOpen) {
      _confirmUntil = null;
      setPump(true, TankLinkUuids.causeButton, beep: false, confirmed: true);
    } else {
      setPump(true, TankLinkUuids.causeButton, beep: false);
    }
  }

  DateTime? _confirmUntil;
  bool get _confirmWindowOpen =>
      _confirmUntil != null && DateTime.now().isBefore(_confirmUntil!);

  /// Double tap: select the next tank.
  void buttonDoubleTap() {
    if (!powered || rebooting || updateInProgress || pairingOpen) return;
    _confirmUntil = null;
    final present = [for (var i = 0; i < slotMax; i++) if (slots[i] != null) i];
    if (present.length < 2) {
      _buzz(TankLinkUuids.buzzEventDenied);
      return;
    }
    final next = present[(present.indexOf(active) + 1) % present.length];
    _buzz(
      switchTank(next)
          ? TankLinkUuids.buzzEventTankSwitch
          : TankLinkUuids.buzzEventDenied,
    );
  }

  /// Held 5 s: the phone pairing window.
  void buttonHoldPairing() {
    if (!powered || rebooting || updateInProgress) return;
    _enterPairing();
  }

  /// Held 15 s: factory reset.
  void buttonHoldReset() {
    if (!powered || rebooting || updateInProgress) return;
    factoryReset();
  }

  // ---- Pump on/off (pump_control) ----

  bool get updateInProgress => _upd.job == _Job.install || otaActive;

  static bool _manual(int cause) =>
      cause == TankLinkUuids.causeApp || cause == TankLinkUuids.causeButton;

  int _startBlocker(bool confirmed, int cause) {
    if (updateInProgress) return 10; // updating: not an error
    if (blocks.isNotEmpty || otaActive) return TankLinkUuids.pumpErrBlocked;
    if (_manual(cause) && flowDetect) {
      // The fill goes wherever the valve points (pump_flow).
      final present = [
        for (var i = 0; i < slotMax; i++)
          if (slots[i] != null) i,
      ];
      if (present.isNotEmpty && present.every(slotFull)) {
        return TankLinkUuids.pumpErrTankFull;
      }
    } else if (slotFull(active)) {
      return TankLinkUuids.pumpErrTankFull;
    }
    if (!confirmed && slotUnconfirmedFull(active)) {
      return TankLinkUuids.pumpErrTankUnconfirmed;
    }
    return TankLinkUuids.pumpErrNone;
  }

  void _denyStart(int code, int cause) {
    if (cause == TankLinkUuids.causeApp) _buzz(TankLinkUuids.buzzEventDenied);
    if (code == 10) return;
    lastError = code;
    notify(Chr.tank);
  }

  void _setError(int code) {
    lastError = code;
    notify(Chr.tank);
  }

  void clearError() {
    if (lastError == 0) return;
    lastError = 0;
    notify(Chr.tank);
  }

  /// Start or stop, with the firmware's checks; [cause] is why.
  void setPump(bool wantOn, int cause, {bool beep = true, bool confirmed = false}) {
    if (!powered) return;
    if (wantOn) {
      final blocker = _startBlocker(confirmed, cause);
      if (blocker != TankLinkUuids.pumpErrNone) {
        _denyStart(blocker, cause);
        return;
      }
    }
    final changed = wantOn != on;
    if (wantOn && !on) {
      fillStartedLocal = localSecondsNow;
      fillStartedBy = cause;
      onSince = DateTime.now();
      lastError = 0;
      _flowOnStart(cause);
      notify(Chr.tank);
    }
    if (!wantOn && on) {
      final ran = runSeconds;
      _addFill(SimFill(fillStartedLocal, ran, active, fillStartedBy, cause));
      if (cause == TankLinkUuids.causeTankFull) {
        _raiseAlert(TankLinkUuids.alertTankFull, _fillArg(active, ran));
      } else if (cause == TankLinkUuids.causeAutoOff) {
        _raiseAlert(TankLinkUuids.alertAutoOff, _fillArg(active, ran));
      } else if (cause == TankLinkUuids.causeNoFlow) {
        _raiseAlert(TankLinkUuids.alertNoWater, _fillArg(active, ran));
      } else if (cause == TankLinkUuids.causeFlowStopped) {
        _raiseAlert(TankLinkUuids.alertWaterStopped, _fillArg(active, ran));
      }
      _afOnStop(fillStartedBy, cause);
      _flowStopAt = DateTime.now();
      _offFlowSince = null;
      _offFlowDone = false;
    }
    if (!wantOn) onSince = null;
    on = wantOn;
    if (changed && beep) _buzzFor(wantOn, cause);
    notify(Chr.state);
  }

  void _buzzFor(bool started, int cause) {
    switch (cause) {
      case TankLinkUuids.causeButton:
        return;
      case TankLinkUuids.causeSchedule:
        _buzz(TankLinkUuids.buzzEventSchedule);
      case TankLinkUuids.causeAutoFill:
      case TankLinkUuids.causeAutoFillTime:
        _buzz(TankLinkUuids.buzzEventAutoFill);
      case TankLinkUuids.causeTankFull:
        _buzz(TankLinkUuids.buzzEventTankFull);
      case TankLinkUuids.causeAutoOff:
        _buzz(TankLinkUuids.buzzEventAutoOff);
      case TankLinkUuids.causeNoFlow:
      case TankLinkUuids.causeFlowStopped:
      case TankLinkUuids.causeWrongTank:
        return; // their alert sounds
      default:
        _buzz(
          started
              ? TankLinkUuids.buzzEventPumpStart
              : TankLinkUuids.buzzEventPumpStop,
        );
    }
  }

  void _addFill(SimFill f) {
    history.insert(0, f);
    if (history.length > 200) history.removeLast();
    notify(Chr.history);
    _save();
  }

  static int _fillArg(int slot, int ranSec) =>
      (slot & 7) | ((ranSec ~/ 300).clamp(0, 31) << 3);

  bool switchTank(int slot) {
    if (slot == active) return true;
    if (on || slot >= slotMax || slots[slot] == null) return false;
    active = slot;
    _onActiveChanged();
    notify(Chr.tanks);
    notify(Chr.tank);
    notify(Chr.sensors);
    _save();
    return true;
  }

  /// Every half second, like pump_control_poll and the other polls.
  void poll() {
    if (!powered || rebooting) return;
    if (pairUntil != null && !pairingOpen) _exitPairing();
    if (tankPairUntil != null && !tankPairingOpen) {
      tankPairUntil = null;
      notify(Chr.tank);
    }
    final a = currentAlert;
    if (a != null && DateTime.now().difference(a.raisedAt) >= a.hold) {
      currentAlert = null;
      onChanged();
    }
    _pollOnline();
    _startDueSchedule();
    _afPoll();
    _flowPoll();
    _enforceAutoOff();
    _pollOta();
    _pollUpdate();
    _pollWifi();
  }

  void _startDueSchedule() {
    if (heldSched >= 0) {
      if (on) {
        heldSched = -1;
      } else if (!slotAwaiting(heldSched)) {
        final slot = heldSched;
        heldSched = -1;
        _startSchedule(slot);
      }
    }
    final now = localNow;
    if (now == null) return;
    final today = localDay(now);
    var slot = -1;
    for (var i = 0; i < schedules.length; i++) {
      final s = schedules[i];
      if (!s.$1 || s.$2 != now.hour || s.$3 != now.minute) continue;
      if (_fired[i] == today) continue;
      _fired[i] = today;
      slot = s.$4;
      break;
    }
    if (slot < 0 || on) return;
    if (slotAwaiting(slot)) {
      heldSched = slot;
      return;
    }
    _startSchedule(slot);
  }

  void _startSchedule(int slot) {
    if (!switchTank(slot)) return;
    setPump(true, TankLinkUuids.causeSchedule);
  }

  void _enforceAutoOff() {
    if (!on) return;
    final mins = slots[active]?.autoOff ?? autoOffDefault;
    if (runSeconds >= mins * 60) setPump(false, TankLinkUuids.causeAutoOff);
  }

  // ---- Tank slots (pump_tanks) ----

  int get nodeCount => nodes.where((n) => n != null).length;
  int get slotCount => slots.where((s) => s != null).length;

  int nodeIndexOf(List<int> mac) {
    for (var i = 0; i < nodeMax; i++) {
      if (nodes[i] != null && sameBytes(nodes[i]!.mac, mac)) return i;
    }
    return -1;
  }

  int _findSlot(int node, int sensor) {
    for (var i = 0; i < slotMax; i++) {
      final s = slots[i];
      if (s != null && s.node == node && s.sensor == sensor) return i;
    }
    return -1;
  }

  void _dropSlot(int i) {
    if (slots[i] == null) return;
    slots[i] = null;
    if (autoFillSlot == i) autoFillSlot = autoFillNone;
    _dropSchedulesFor(i);
  }

  int _createSlot(int node, int sensor, int autoOff) {
    for (var i = 0; i < slotMax; i++) {
      if (slots[i] != null) continue;
      slots[i] = SimSlot(node: node, sensor: sensor, autoOff: autoOff);
      if (autoFillSlot == i) autoFillSlot = autoFillNone;
      _dropSchedulesFor(i);
      return i;
    }
    return -1;
  }

  void _dropSchedulesFor(int slot) {
    final before = schedules.length;
    schedules = [for (final s in schedules) if (s.$4 != slot) s];
    if (schedules.length != before) _fired.clear();
  }

  /// The invariants of pump_tanks.h, after any change.
  void _normalize() {
    final count = nodeCount;
    var keptOrphan = false;
    for (var i = 0; i < slotMax; i++) {
      final s = slots[i];
      if (s == null) continue;
      bool keep;
      if (s.node == nodeNone) {
        keep = count == 0 && !keptOrphan;
        if (keep) {
          keptOrphan = true;
          s.sensor = 0;
        }
      } else {
        final n = s.node < nodeMax ? nodes[s.node] : null;
        keep = n != null &&
            s.sensor <= 1 &&
            (s.sensor == 0 || n.mode == TankLinkUuids.sensorModeTwo) &&
            _findSlot(s.node, s.sensor) == i;
      }
      if (!keep) _dropSlot(i);
    }
    for (var n = 0; n < nodeMax; n++) {
      final node = nodes[n];
      if (node == null) continue;
      var first = _findSlot(n, 0);
      if (first < 0) first = _createSlot(n, 0, autoOffDefault);
      if (node.mode == TankLinkUuids.sensorModeTwo && _findSlot(n, 1) < 0) {
        _createSlot(n, 1, first >= 0 ? slots[first]!.autoOff : autoOffDefault);
      }
    }
    if (count == 0 && !keptOrphan) _createSlot(nodeNone, 0, autoOffDefault);
    if (active >= slotMax || slots[active] == null) {
      active = slots.indexWhere((s) => s != null);
      if (active < 0) active = 0;
    }
    final several = slotCount > 1;
    for (var i = 0; i < slotMax; i++) {
      final s = slots[i];
      if (s == null) continue;
      if (s.name.isEmpty || (several && s.name == 'Tank')) {
        s.name = several ? 'Tank ${i + 1}' : 'Tank';
      }
    }
    if (autoFillSlot != autoFillNone && !canAutoFill(autoFillSlot)) {
      autoFillSlot = autoFillNone;
    }
  }

  bool canAutoFill(int slot) {
    final s = slot < slotMax ? slots[slot] : null;
    return s != null && s.node != nodeNone && nodes[s.node] != null;
  }

  int slotNode(int slot) {
    final s = slot < slotMax ? slots[slot] : null;
    if (s == null || s.node == nodeNone || nodes[s.node] == null) {
      return nodeNone;
    }
    return s.node;
  }

  int get activeNode => slotNode(active);

  int nodeMode(int node) =>
      node < nodeMax ? nodes[node]?.mode ?? 0 : TankLinkUuids.sensorModeOff;

  bool slotIsFull(int slot, int raw) {
    final s = slot < slotMax ? slots[slot] : null;
    if (s == null || slotNode(slot) == nodeNone) return false;
    if (s.sensor == 1 && nodes[s.node]!.mode == TankLinkUuids.sensorModeTwo) {
      return raw & 0x02 != 0;
    }
    return raw & 0x01 != 0;
  }

  bool slotHasFlow(int slot) {
    final node = slotNode(slot);
    return node != nodeNone && nodes[node]!.mode == TankLinkUuids.sensorModeFlow;
  }

  /// The paddle pulls pin 2 low while water arrives.
  bool slotIsFlowing(int slot, int raw) => slotHasFlow(slot) && raw & 0x02 == 0;

  /// Every tank has a flow sensor (pump_tanks_flow_detect).
  bool get flowDetect {
    var n = 0;
    for (var i = 0; i < slotMax; i++) {
      if (slots[i] == null) continue;
      if (!slotHasFlow(i)) return false;
      n++;
    }
    return n > 0;
  }

  bool slotIsLow(int slot, int raw) {
    if (!canAutoFill(slot)) return false;
    final s = slots[slot]!;
    final emptyFloat =
        s.sensor == 0 && nodes[s.node]!.mode == TankLinkUuids.sensorModeEmpty;
    if (emptyFloat) return raw & 0x02 == 0;
    return !slotIsFull(slot, raw);
  }

  // ---- Tank sensors (lora_link) ----

  int staleSec(int node) {
    var beat = tankBeatSec;
    if (node < nodeMax && nodes[node] != null && nodes[node]!.beatSec > beat) {
      beat = nodes[node]!.beatSec;
    }
    final stale = beat * 5 ~/ 2;
    return stale < 30 ? 30 : stale;
  }

  int ageSec(int node) {
    final n = node < nodeMax ? nodes[node] : null;
    if (n == null || !n.heard || n.lastRx == null) return 0xFFFF;
    return DateTime.now().difference(n.lastRx!).inSeconds.clamp(0, 0xFFFF);
  }

  bool nodeOnline(int node) {
    final n = node < nodeMax ? nodes[node] : null;
    return n != null && n.heard && ageSec(node) <= staleSec(node);
  }

  bool slotFull(int slot) {
    final node = slotNode(slot);
    return node != nodeNone &&
        nodeOnline(node) &&
        slotIsFull(slot, nodes[node]!.flags);
  }

  bool slotUnconfirmedFull(int slot) {
    final node = slotNode(slot);
    if (node == nodeNone || nodeOnline(node)) return false;
    final n = nodes[node]!;
    if (n.heard) return slotIsFull(slot, n.flags);
    return n.bootFlagsKnown && slotIsFull(slot, n.bootFlags);
  }

  bool slotAwaiting(int slot) {
    final node = slotNode(slot);
    return node != nodeNone &&
        !nodes[node]!.freshSinceBoot &&
        uptime.inSeconds < staleSec(node);
  }

  bool slotFresh(int slot) {
    final node = slotNode(slot);
    return node != nodeNone &&
        nodeOnline(node) &&
        nodes[node]!.seqKnown &&
        nodes[node]!.freshSinceBoot;
  }

  bool slotLow(int slot) =>
      slotFresh(slot) && slotIsLow(slot, nodes[slotNode(slot)]!.flags);

  bool slotOnline(int slot) => nodeOnline(slotNode(slot));

  bool slotFlowing(int slot) =>
      slotFresh(slot) && slotIsFlowing(slot, nodes[slotNode(slot)]!.flags);

  void _restoreLast(int n) {
    final node = nodes[n];
    if (node == null || node.savedFlags == null) return;
    node.bootFlags = node.savedFlags!;
    node.bootFlagsKnown = true;
    final now = localNow;
    if (now == null) return;
    var age = localSeconds(now) - node.savedRxLocal;
    if (age < -120) return;
    if (age < 0) age = 0;
    node
      ..heard = true
      ..lastRx = DateTime.now().subtract(Duration(seconds: age))
      ..flags = node.savedFlags!
      ..bat = node.savedBat
      ..fw = node.savedFw
      ..hwRev = 1
      ..rssi = node.savedRssi;
    node.wasOnline = nodeOnline(n);
  }

  void _clearUnconfirmedError() {
    if (lastError == TankLinkUuids.pumpErrTankUnconfirmed &&
        !slotUnconfirmedFull(active)) {
      clearError();
    }
  }

  void _onActiveChanged() {
    final node = activeNode;
    if (lastError == TankLinkUuids.pumpErrTankOffline &&
        (node == nodeNone || nodeOnline(node))) {
      clearError();
    }
    _clearUnconfirmedError();
  }

  void _pollOnline() {
    final act = activeNode;
    for (var n = 0; n < nodeMax; n++) {
      final node = nodes[n];
      if (node == null) continue;
      final online = nodeOnline(n);
      if (node.wasOnline && !online) {
        node.wasOnline = false;
        if (n == act) {
          _setError(TankLinkUuids.pumpErrTankOffline);
          _raiseAlert(TankLinkUuids.alertTankOffline, active);
        }
        notify(Chr.sensors);
      } else if (online && !node.wasOnline) {
        node.wasOnline = true;
        if (n == act && lastError == TankLinkUuids.pumpErrTankOffline) {
          clearError();
        }
      }
    }
  }

  void _applyTankPacket(int n, TankSensorSim t, int flags) {
    final node = nodes[n]!;
    node
      ..heard = true
      ..freshSinceBoot = true
      ..lastRx = DateTime.now()
      ..flags = flags
      ..bat = t.battery
      ..fault = t.fault
      ..fw = [...t.fw]
      ..hwRev = t.hwRev
      ..rssi = t.rssi
      ..snr = t.snr;
    _noteBattery(n, t.battery);
    _noteBatteryAlert(n, t.battery);
    final isActive = n == activeNode;
    if (isActive) {
      _clearUnconfirmedError();
      if (slotIsFull(active, flags) && on && _activeFullStops) {
        setPump(false, TankLinkUuids.causeTankFull);
      }
    }
    final now = localNow;
    if (now != null) {
      node
        ..savedFlags = flags
        ..savedRxLocal = localSeconds(now)
        ..savedBat = t.battery
        ..savedFw = [...t.fw]
        ..savedRssi = node.rssi;
    }
    if (isActive) notify(Chr.tank);
    notify(Chr.sensors);
    _save();
  }

  /// A STATUS from a tank sensor. Returns the update interval the pump's
  /// answer carries, or null when nothing answers.
  int? onTankStatus(TankSensorSim t, int flags) {
    if (!powered || rebooting) return null;
    final n = nodeIndexOf(t.id);
    if (n < 0) return null;
    final node = nodes[n]!;
    if (t.key == null || !sameBytes(node.key, t.key!)) return null;
    if (node.seqKnown && t.seq < node.lastSeq) return null;
    node.beatSec = t.beatSec;
    if (!node.seqKnown || t.seq != node.lastSeq) {
      node
        ..lastSeq = t.seq
        ..seqKnown = true;
      _applyTankPacket(n, t, flags);
    } else {
      node
        ..rssi = t.rssi
        ..snr = t.snr;
      if (n == activeNode) notify(Chr.tank);
      notify(Chr.sensors);
    }
    return tankBeatSec;
  }

  /// A PAIR with the tank's new link key. True when this pump took it.
  bool onTankPair(TankSensorSim t, Uint8List newKey, int flags) {
    if (!powered || rebooting || !tankPairingOpen) return false;
    var n = nodeIndexOf(t.id);
    var added = false;
    if (n < 0) {
      n = nodes.indexWhere((x) => x == null);
      if (n < 0) return false;
      final first = nodeCount == 0;
      nodes[n] = SimNode(Uint8List.fromList(t.id), newKey);
      added = true;
      if (first) {
        for (final s in slots) {
          if (s != null && s.node == nodeNone) {
            s
              ..node = n
              ..sensor = 0;
            break;
          }
        }
      }
      _normalize();
      batteryLog.remove(n);
    }
    final node = nodes[n]!
      ..key = newKey
      ..seqKnown = false;
    if (added) node.resetRadio();
    tankPairUntil = null;
    _buzz(TankLinkUuids.buzzEventPairing);
    node
      ..lastSeq = t.seq
      ..seqKnown = true
      ..beatSec = t.beatSec;
    _applyTankPacket(n, t, flags);
    _onActiveChanged();
    notify(Chr.tank);
    notify(Chr.tanks);
    notify(Chr.sensors);
    _save();
    return true;
  }

  /// Demo set-up: [t] is already paired with this pump, in [mode]. Returns
  /// its sensor index.
  int seedSensor(TankSensorSim t, int mode) {
    final n = nodes.indexWhere((x) => x == null);
    final key = randomBytes(16);
    final first = nodeCount == 0;
    nodes[n] = SimNode(Uint8List.fromList(t.id), key)..mode = mode;
    if (first) {
      for (final s in slots) {
        if (s != null && s.node == nodeNone) s.node = n;
      }
    }
    _normalize();
    t
      ..key = key
      ..pumpId = hexOf(deviceId)
      ..beatSec = tankBeatSec;
    return n;
  }

  /// An UNPAIR: the tank left for another pump (or cancelled pairing).
  void onTankUnpair(TankSensorSim t, Uint8List oldKey) {
    if (!powered || rebooting) return;
    final n = nodeIndexOf(t.id);
    if (n < 0 || !sameBytes(nodes[n]!.key, oldKey)) return;
    if (unpairNode(n)) {
      _raiseAlert(TankLinkUuids.alertSensorRemoved, n);
    }
  }

  /// Remove a sensor: refused while the pump fills one of its tanks.
  bool unpairNode(int n) {
    if (n >= nodeMax || nodes[n] == null) return false;
    if (on && activeNode == n) return false;
    if (nodeCount == 1) {
      final keep = _findSlot(n, 0);
      if (keep >= 0) slots[keep]!.node = nodeNone;
    }
    nodes[n] = null;
    _normalize();
    batteryLog.remove(n);
    _batteryAlertAt.remove(n);
    _onActiveChanged();
    notify(Chr.tank);
    notify(Chr.tanks);
    notify(Chr.sensors);
    notify(Chr.sched);
    notify(Chr.battery);
    _save();
    return true;
  }

  void _noteBattery(int n, int pct) {
    final now = localNow;
    if (now == null || pct == 0) return;
    final day = localDay(now);
    final log = batteryLog.putIfAbsent(n, () => []);
    if (log.isNotEmpty && log.last.$1 == day) {
      final d = log.last;
      final next = (day, pct < d.$2 ? pct : d.$2, pct > d.$3 ? pct : d.$3);
      if (next == d) return;
      log[log.length - 1] = next;
    } else {
      log.add((day, pct, pct));
      while (log.length > 14) {
        log.removeAt(0);
      }
    }
    notify(Chr.battery);
  }

  // ---- Auto-fill (pump_autofill) ----

  bool _anyWindowOpen(DateTime now) =>
      afWindows.any((w) => w.enabled && w.openAt(now));

  int _minutesToNext(DateTime now) {
    int? best;
    for (final w in afWindows) {
      if (!w.enabled) continue;
      final m = w.minutesUntil(now);
      if (m != null && (best == null || m < best)) best = m;
    }
    return best == null ? 0xFFFF : best.clamp(0, 0xFFFE);
  }

  (int, int) _afStep() {
    var wait = 0xFFFF;
    final slot = autoFillSlot;
    final detect = flowDetect;
    final selected = slot == active || detect;
    if (slot != _afSlot || !selected) {
      _afSlot = slot;
      _afArmed = false;
      _afPaused = false;
    }
    if (_afArmReq) {
      _afArmReq = false;
      _afArmed = true;
      _afPaused = false;
    }
    if (slot == autoFillNone || !canAutoFill(slot)) {
      _afArmed = _afPaused = false;
      return (TankLinkUuids.afStateOff, wait);
    }
    if (!selected) return (TankLinkUuids.afStateNotSelected, wait);
    final limited = afFlags & 1 != 0;
    final now = localNow;
    if (on) {
      if (fillStartedBy != TankLinkUuids.causeAutoFill) {
        return (
          slotLow(slot) ? TankLinkUuids.afStatePumpOn : TankLinkUuids.afStateWatching,
          wait,
        );
      }
      if (limited && afFlags & 2 != 0 && now != null && !_anyWindowOpen(now)) {
        setPump(false, TankLinkUuids.causeAutoFillTime);
        return (TankLinkUuids.afStateWaitTime, _minutesToNext(now));
      }
      return (TankLinkUuids.afStateFilling, wait);
    }
    if (!slotOnline(slot)) return (TankLinkUuids.afStateOffline, wait);
    if (slotFull(slot)) _afPaused = false;
    if (!slotFresh(slot)) return (TankLinkUuids.afStateWatching, wait);
    if (!slotLow(slot)) {
      _afArmed = true;
      return (TankLinkUuids.afStateWatching, wait);
    }
    if (_afPaused) return (TankLinkUuids.afStatePaused, wait);
    if (!_afArmed) return (TankLinkUuids.afStateWaitArm, wait);
    if (!paired || blocks.isNotEmpty || otaActive || updateInProgress) {
      return (TankLinkUuids.afStateBusy, wait);
    }
    if (limited) {
      if (now == null) return (TankLinkUuids.afStateNoClock, wait);
      if (!_anyWindowOpen(now)) {
        return (TankLinkUuids.afStateWaitTime, _minutesToNext(now));
      }
    }
    if (_afLastStop != null) {
      final left = Duration(minutes: afGap) - DateTime.now().difference(_afLastStop!);
      if (left > Duration.zero) {
        return (TankLinkUuids.afStateCooldown, (left.inSeconds + 59) ~/ 60);
      }
    }
    if (detect && !switchTank(slot)) return (TankLinkUuids.afStateBusy, wait);
    _afArmed = false;
    setPump(true, TankLinkUuids.causeAutoFill);
    return (on ? TankLinkUuids.afStateFilling : TankLinkUuids.afStateWatching, wait);
  }

  void _afPoll() {
    final (state, wait) = _afStep();
    afState = state;
    afWait = wait;
    final sent = (afState, _afSlot, afWait);
    if (sent != _afSent) {
      _afSent = sent;
      notify(Chr.autoFill);
    }
  }

  void _afOnStop(int startedBy, int cause) {
    _afLastStop = DateTime.now();
    if (startedBy != TankLinkUuids.causeAutoFill) return;
    switch (cause) {
      case TankLinkUuids.causeTankFull:
        break;
      case TankLinkUuids.causeAutoFillTime:
      case TankLinkUuids.causeSystem:
        _afArmed = true;
      default:
        _afPaused = true;
    }
  }

  // ---- Flow sensors (pump_flow) ----

  int _flowTarget = 0;
  bool _flowManual = false;
  bool _flowCheck = false;
  bool _flowAlways = false;
  bool _flowPastFull = false;
  bool _flowSeen = false;
  DateTime? _flowLostSince;
  DateTime? _flowWrongSince;

  /// Seconds the water took to arrive in the last fill that saw it.
  int? flowLastArrival;

  /// A restart counts as a stop (the pump sends Stop at boot).
  DateTime? _flowStopAt;
  DateTime? _offFlowSince;
  bool _offFlowAfterStop = false;
  bool _offFlowDone = false;

  void _flowOnStart(int cause) {
    _flowTarget = active;
    _flowManual = _manual(cause);
    _flowAlways = flowDetect;
    _flowPastFull = _flowManual && _flowAlways && slotFull(active);
    _flowCheck =
        (flowFlags & TankLinkUuids.flowDryRun != 0 || _flowAlways) &&
        slotHasFlow(active);
    _flowSeen = false;
    _flowLostSince = _flowWrongSince = _offFlowSince = null;
    _offFlowDone = false;
  }

  bool get _activeFullStops => !(_flowPastFull && on && active == _flowTarget);

  List<int> get _presentSlots => [
    for (var i = 0; i < slotMax; i++)
      if (slots[i] != null) i,
  ];

  void _follow(int slot) {
    if (slot == active || !slotHasFlow(slot)) return;
    active = slot;
    _onActiveChanged();
    notify(Chr.tanks);
    notify(Chr.tank);
    notify(Chr.sensors);
    _save();
  }

  void _stopWrongTank(int went) {
    final target = _flowTarget;
    setPump(false, TankLinkUuids.causeWrongTank);
    _setError(TankLinkUuids.pumpErrWrongTank);
    _raiseAlert(TankLinkUuids.alertWrongTank, (target & 7) | ((went & 7) << 3));
    switchTank(went);
  }

  void _flowPoll() {
    final now = DateTime.now();
    final flowing = _presentSlots.where(slotFlowing).firstOrNull;
    if (on) {
      final full = _presentSlots
          .where((s) => slotFlowing(s) && slotFull(s))
          .firstOrNull;
      if (full != null) {
        if (!_flowManual &&
            full != _flowTarget &&
            slotHasFlow(_flowTarget) &&
            !slotFlowing(_flowTarget)) {
          _stopWrongTank(full);
          return;
        }
        _follow(full);
        setPump(false, TankLinkUuids.causeTankFull);
        return;
      }
      if (flowing != null && !_flowSeen) {
        _flowSeen = true;
        flowLastArrival = runSeconds;
        notify(Chr.settings);
      }
      if (flowing != null && slotHasFlow(active) && !slotFlowing(active)) {
        if (_flowManual) {
          _follow(flowing);
          _flowWrongSince = null;
        } else if (_flowWrongSince == null) {
          _flowWrongSince = now;
        } else if (now.difference(_flowWrongSince!).inSeconds >=
            TankLinkUuids.flowWrongTankSec) {
          _stopWrongTank(flowing);
          return;
        }
      } else {
        _flowWrongSince = null;
      }
      if (!_flowCheck ||
          !(_flowAlways || flowFlags & TankLinkUuids.flowDryRun != 0)) {
        return;
      }
      if (!_flowSeen) {
        if (runSeconds >= flowPrimeSec) {
          setPump(false, TankLinkUuids.causeNoFlow);
          _setError(TankLinkUuids.pumpErrNoWater);
        }
        return;
      }
      if (flowing != null) {
        _flowLostSince = null;
      } else if (_flowLostSince == null) {
        _flowLostSince = now;
      } else if (now.difference(_flowLostSince!).inSeconds >=
          TankLinkUuids.flowLostSec) {
        setPump(false, TankLinkUuids.causeFlowStopped);
        _setError(TankLinkUuids.pumpErrWaterStopped);
      }
      return;
    }
    final offFlowing =
        starterType == TankLinkUuids.starterNone ? null : flowing;
    if (offFlowing == null) {
      _offFlowSince = null;
      _offFlowDone = false;
      return;
    }
    const grace = Duration(seconds: 60);
    if (_offFlowSince == null) {
      _offFlowSince = now;
      final stop = _flowStopAt ?? bootAt;
      _offFlowAfterStop = now.difference(stop) < grace;
    }
    if (_offFlowDone || now.difference(_offFlowSince!) < grace) return;
    _offFlowDone = true;
    // The pretend motor stops whenever the pump sends Stop.
    _raiseAlert(
      TankLinkUuids.alertWaterOff,
      (offFlowing & 7) | (_offFlowAfterStop ? 0x08 : 0),
    );
    _setError(TankLinkUuids.pumpErrWaterOff);
  }

  // ---- Alerts (pump_alert) ----

  void _raiseAlert(int type, int arg) {
    if (type == TankLinkUuids.alertPowerCut ||
        type == TankLinkUuids.alertTankOffline ||
        type == TankLinkUuids.alertSensorRemoved ||
        type == TankLinkUuids.alertNoWater ||
        type == TankLinkUuids.alertWaterStopped ||
        type == TankLinkUuids.alertWrongTank ||
        type == TankLinkUuids.alertWaterOff) {
      _buzz(TankLinkUuids.buzzEventAlert);
    } else if (type == TankLinkUuids.alertBatteryLow) {
      _buzz(TankLinkUuids.buzzEventBatteryLow);
    }
    final key = alertKey;
    if (key == null) return;
    if (type == TankLinkUuids.alertTankOffline) {
      final last = _offlineAlertAt;
      if (last != null &&
          DateTime.now().difference(last) < const Duration(minutes: 30)) {
        return;
      }
      _offlineAlertAt = DateTime.now();
    }
    alertSeq = alertSeq == 255 ? 1 : alertSeq + 1;
    final tag = hmac(key, [...deviceId, alertSeq, type, arg]).sublist(0, 4);
    final a = SimAlert(
      alertSeq,
      type,
      arg,
      tag,
      DateTime.now(),
      type == TankLinkUuids.alertTest
          ? const Duration(minutes: 2)
          : const Duration(hours: 1),
    );
    currentAlert = a;
    alertLog.insert(0, a);
    if (alertLog.length > 8) alertLog.removeLast();
    notify(Chr.alertLog);
    _save();
  }

  void _noteBatteryAlert(int n, int pct) {
    if (pct == 0 || pct > TankLinkUuids.tankBatteryLowPct) return;
    final last = _batteryAlertAt[n];
    if (last != null &&
        DateTime.now().difference(last) < const Duration(hours: 8)) {
      return;
    }
    _batteryAlertAt[n] = DateTime.now();
    _raiseAlert(TankLinkUuids.alertBatteryLow, (n & 3) | ((pct ~/ 2) << 2));
  }

  /// Phones were removed: a new key for those who stay, none if nobody does.
  void _phonesRemoved({required bool someRemain}) {
    currentAlert = null;
    alertLog.clear();
    _batteryAlertAt.clear();
    alertKey = someRemain ? randomBytes(16) : null;
    notify(Chr.alertLog);
    _save();
  }

  // ---- Buzzer (pump_buzz) ----

  bool _inQuietHours() {
    if (buzzFlags & 2 == 0) return false;
    final now = localNow;
    if (now == null) return false;
    return SimWindow(true, 0x7f, quietStart, quietEnd).openAt(now);
  }

  void _buzz(int event) {
    if (buzzFlags & 1 == 0 || (buzzEvents >> event) & 1 == 0) return;
    if (_inQuietHours()) {
      final always = event == TankLinkUuids.buzzEventButton ||
          event == TankLinkUuids.buzzEventDenied ||
          event == TankLinkUuids.buzzEventTankSwitch;
      if (!always || buzzFlags & 4 == 0) return;
    }
    lastBeep = SimBeep(event, buzzSounds[event], DateTime.now());
    onChanged();
  }

  // ---- Phones (pump_pair) ----

  void _enterPairing() {
    setPump(false, TankLinkUuids.causeSystem);
    blocks.add('pairing');
    pairUntil = DateTime.now().add(const Duration(minutes: 1));
    _buzz(TankLinkUuids.buzzEventPairing);
    onChanged();
  }

  void _exitPairing() {
    if (pairUntil == null) return;
    pairUntil = null;
    blocks.remove('pairing');
    onChanged();
  }

  /// A Pair write while the window is open: a token for this phone.
  (int, Uint8List?) claim(SimSession s) {
    if (!pairingOpen) return (ApiStatus.notAuth, null);
    final i = phones.indexWhere((p) => p == null);
    if (i < 0) return (ApiStatus.noMem, null);
    final token = randomBytes(16);
    phones[i] = token;
    _buzz(TankLinkUuids.buzzEventPairing);
    s
      ..authed = true
      ..phone = i;
    _exitPairing();
    _save();
    return (ApiStatus.ok, token);
  }

  int _checkAuth(List<int> nonce, List<int> answer) {
    for (var i = 0; i < phonesMax; i++) {
      final t = phones[i];
      if (t != null && sameBytes(authAnswer(t, nonce), answer)) return i;
    }
    return -1;
  }

  void factoryReset() {
    setPump(false, TankLinkUuids.causeSystem, beep: false);
    blocks.add('reset');
    for (var i = 0; i < phonesMax; i++) {
      phones[i] = null;
    }
    led = 70;
    starterType = TankLinkUuids.starterNone;
    pulseMs = TankLinkUuids.relayPulseMsDefault;
    autoUpdate = true;
    name = '';
    tankBeatSec = TankLinkUuids.tankUpdateDefaultSec;
    flowDlpm = 0;
    watts = 750;
    priceCenti = 0;
    currency = [...utf8.encode('₹'), 0];
    for (var i = 0; i < nodeMax; i++) {
      nodes[i] = null;
    }
    for (var i = 0; i < slotMax; i++) {
      slots[i] = null;
    }
    active = 0;
    autoFillSlot = autoFillNone;
    schedules = [];
    history.clear();
    batteryLog.clear();
    buzzFlags = 0x01 | 0x04;
    buzzEvents = ((1 << 14) - 1) & ~(1 << 10);
    buzzSounds = [0, 2, 0, 5, 3, 4, 2, 3, 8, 7, 1, 0, 0, 3];
    quietStart = 22 * 60;
    quietEnd = 7 * 60;
    afFlags = 0;
    afGap = 15;
    afWindows = [];
    wifiSsid = wifiPass = null;
    alertKey = null;
    alertSeq = 0;
    interrupt = null;
    _save();
    restart();
  }

  // ---- Notifications ----

  /// Send [chr]'s value to every connection that may see it.
  void notify(int chr) {
    final needsAuth = chr != Chr.state && chr != Chr.otaStatus;
    for (final s in [...sessions]) {
      if (needsAuth && !s.authed) continue;
      s.onNotify(chr, _notifyPayload(chr, s));
    }
    onChanged();
  }
}
