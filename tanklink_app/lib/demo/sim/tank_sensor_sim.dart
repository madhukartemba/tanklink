import 'dart:typed_data';

import 'sim_bytes.dart';

/// What the sensor's second input is wired to.
enum Pin2 { none, emptyFloat, secondTank, flow }

/// A pretend tank sensor: the tank (or two) it sits on, its floats, battery
/// and radio. It sends a status to its pump every update interval and when a
/// float changes, like `tank_node`; the pump decides what the floats mean.
class TankSensorSim {
  TankSensorSim({
    required this.id,
    required this.label,
    this.levelA = 60,
    this.levelB = 60,
    this.pin2 = Pin2.none,
    this.battery = 90,
    List<int>? fw,
    this.rssiBase = -88,
  }) : fw = fw ?? [0, 9, 0];

  /// The tank's MAC, its id on the radio.
  final Uint8List id;
  String label;

  /// Water in the tank on input 1, and on input 2 when [pin2] is a second
  /// tank, in percent.
  double levelA;
  double levelB;
  Pin2 pin2;

  /// Water is coming in on input 1's tank (the world sets it every step):
  /// a flow paddle on input 2 closes.
  bool inflow = false;
  int battery;
  List<int> fw;
  final int hwRev = 1;
  int rssiBase;

  /// The tank's own light code (0 = none).
  int fault = 0;

  /// Too far from its pump: nothing it sends arrives.
  bool outOfRange = false;

  /// The pump it is paired with (device id hex) and the link key.
  String? pumpId;
  Uint8List? key;
  int seq = 1;

  /// Seconds it sleeps between updates; it takes the pump's setting from the
  /// pump's answer, for the sleep after that.
  int beatSec = 300;
  DateTime nextSend = DateTime.now();

  /// Updates in a row its pump didn't answer (3 = the "no answer" light).
  int misses = 0;
  bool _buttonFlag = false;

  /// Pairing mode (button held 3 s): sends PAIR until a pump takes it.
  DateTime? pairingUntil;
  DateTime nextPairTry = DateTime.now();

  /// Bluetooth for updates, open for 10 s after a short press, and for as
  /// long as a phone stays connected.
  DateTime? bleUntil;
  int bleConnections = 0;

  static const fullMark = 95.0;
  static const emptyMark = 20.0;

  bool _fullA = false, _fullB = false, _aboveEmpty = true;

  bool get bleOpen =>
      bleConnections > 0 ||
      (bleUntil != null && DateTime.now().isBefore(bleUntil!));

  bool get pairing =>
      pairingUntil != null && DateTime.now().isBefore(pairingUntil!);

  String get serial => hexOf(id.sublist(4)).toUpperCase();

  /// Raw float bits as the radio packet carries them: bit 0 = input 1 high,
  /// bit 1 = input 2 high (pull-ups: an empty input reads high), bit 2 =
  /// button, bit 3 = pairing mode.
  int get flags {
    var f = 0;
    if (_fullA) f |= 0x01;
    final pin2High = switch (pin2) {
      Pin2.none => true,
      Pin2.emptyFloat => _aboveEmpty,
      Pin2.secondTank => _fullB,
      Pin2.flow => !inflow,
    };
    if (pin2High) f |= 0x02;
    if (_buttonFlag) f |= 0x04;
    if (pairing) f |= 0x08;
    return f;
  }

  /// Floats follow the water, with a little hysteresis like a real float.
  /// True when one of them changed (the tank wakes and sends at once).
  bool updateFloats() {
    final before = flags;
    _fullA = _fullA ? levelA >= fullMark - 2 : levelA >= fullMark;
    _fullB = _fullB ? levelB >= fullMark - 2 : levelB >= fullMark;
    _aboveEmpty = _aboveEmpty ? levelA > emptyMark - 2 : levelA > emptyMark;
    return flags != before;
  }

  /// A short press: sends a status now and opens Bluetooth for updates.
  void pressButton() {
    _buttonFlag = true;
    nextSend = DateTime.now();
    bleUntil = DateTime.now().add(const Duration(seconds: 10));
  }

  /// Held 3 s: pairing mode for a minute.
  void holdButton() {
    pairingUntil = DateTime.now().add(const Duration(minutes: 1));
    nextPairTry = DateTime.now();
  }

  void clearButtonFlag() => _buttonFlag = false;

  int get rssi => jitter(rssiBase, 3);
  int get snr => jitter(rssiBase > -95 ? 8 : 2, 2);

  Map<String, dynamic> toJson() => {
    'id': hexOf(id),
    'label': label,
    'levelA': levelA,
    'levelB': levelB,
    'pin2': pin2.name,
    'battery': battery,
    'fw': fw,
    'rssi': rssiBase,
    'fault': fault,
    'outOfRange': outOfRange,
    'pumpId': pumpId,
    'key': key == null ? null : hexOf(key!),
    'seq': seq,
    'beat': beatSec,
  };

  static TankSensorSim fromJson(Map<String, dynamic> j) {
    final t = TankSensorSim(
      id: unhex(j['id'] as String),
      label: j['label'] as String,
      levelA: (j['levelA'] as num).toDouble(),
      levelB: (j['levelB'] as num).toDouble(),
      pin2: Pin2.values.byName(j['pin2'] as String),
      battery: j['battery'] as int,
      fw: (j['fw'] as List).cast<int>(),
      rssiBase: j['rssi'] as int,
    )
      ..fault = j['fault'] as int
      ..outOfRange = j['outOfRange'] as bool
      ..pumpId = j['pumpId'] as String?
      ..key = j['key'] == null ? null : unhex(j['key'] as String)
      ..seq = j['seq'] as int
      ..beatSec = j['beat'] as int;
    t.updateFloats();
    return t;
  }
}
