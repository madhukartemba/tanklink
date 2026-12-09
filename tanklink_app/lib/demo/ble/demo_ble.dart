import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';

import '../../ble/tanklink_uuids.dart';
import '../demo_world.dart';
import '../sim/pump_sim.dart';
import '../sim/sim_bytes.dart';
import '../sim/tank_sensor_sim.dart';

/// The Bluetooth stack the demo app runs on: flutter_blue_plus talks to this
/// instead of the phone's radio. It shows the world's pretend pumps and tank
/// sensors in scans and passes reads, writes and notifications to them, with
/// the errors Android reports for the firmware's answers.
final class DemoBle extends FlutterBluePlusPlatform {
  DemoBle();

  /// The world open now. flutter_blue_plus listens to the first platform it
  /// is given for the life of the process, so there is one DemoBle, and it
  /// always shows the current world (a test opens a new one each time).
  DemoWorld get world => DemoWorld.instance;

  final _adapter = StreamController<BmBluetoothAdapterState>.broadcast();
  final _conn = StreamController<BmConnectionStateResponse>.broadcast();
  final _services = StreamController<BmDiscoverServicesResult>.broadcast();
  final _received = StreamController<BmCharacteristicData>.broadcast();
  final _written = StreamController<BmCharacteristicData>.broadcast();
  final _descWritten = StreamController<BmDescriptorData>.broadcast();
  final _mtu = StreamController<BmMtuChangedResponse>.broadcast();
  final _rssi = StreamController<BmReadRssiResult>.broadcast();
  final _scan = StreamController<BmScanResponse>.broadcast();

  final _links = <String, _Link>{};
  Timer? _scanTimer;

  static final _cccd = Guid('00002902-0000-1000-8000-00805f9b34fb');

  // ---- Streams ----

  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged => _adapter.stream;
  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged => _conn.stream;
  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => _services.stream;
  @override
  Stream<BmCharacteristicData> get onCharacteristicReceived => _received.stream;
  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten => _written.stream;
  @override
  Stream<BmDescriptorData> get onDescriptorWritten => _descWritten.stream;
  @override
  Stream<BmMtuChangedResponse> get onMtuChanged => _mtu.stream;
  @override
  Stream<BmReadRssiResult> get onReadRssi => _rssi.stream;
  @override
  Stream<BmScanResponse> get onScanResponse => _scan.stream;

  /// Every reply comes a moment later, as it does over the air.
  void _later(void Function() f, [int ms = 15]) =>
      Timer(Duration(milliseconds: ms), f);

  // ---- Adapter ----

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;

  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);

  @override
  Future<BmBluetoothAdapterName> getAdapterName(
    BmBluetoothAdapterNameRequest request,
  ) async => BmBluetoothAdapterName(adapterName: 'Demo phone');

  @override
  Future<bool> setLogLevel(BmSetLogLevelRequest request) async => true;

  @override
  Future<bool> setOptions(BmSetOptionsRequest request) async => true;

  @override
  Future<bool> turnOn(BmTurnOnRequest request) async => false;

  @override
  Future<BmDevicesList> getSystemDevices(BmSystemDevicesRequest request) async =>
      BmDevicesList(
        devices: [
          for (final e in _links.entries)
            BmBluetoothDevice(
              remoteId: DeviceIdentifier(e.key),
              platformName: e.value.name,
            ),
        ],
      );

  // ---- Scanning ----

  @override
  Future<bool> startScan(BmScanSettings request) async {
    _scanTimer?.cancel();
    void emit() {
      final ads = [
        for (final p in world.pumps)
          if (p.advertising) _pumpAd(p),
        for (final t in world.tanks)
          if (t.bleOpen && !t.outOfRange && t.key != null) _tankAd(t),
      ].where((a) => _matches(a, request)).toList();
      if (ads.isNotEmpty) {
        _scan.add(
          BmScanResponse(
            advertisements: ads,
            success: true,
            errorCode: 0,
            errorString: '',
          ),
        );
      }
    }

    _later(emit, 300);
    _scanTimer = Timer.periodic(const Duration(milliseconds: 900), (_) => emit());
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async {
    _scanTimer?.cancel();
    _scanTimer = null;
    return true;
  }

  BmScanAdvertisement _pumpAd(PumpSim p) => BmScanAdvertisement(
    remoteId: DeviceIdentifier(p.remoteId),
    platformName: p.advName,
    advName: p.advName,
    connectable: true,
    txPowerLevel: null,
    appearance: null,
    manufacturerData: {TankLinkUuids.tankMfgCompanyId: p.advData},
    serviceData: const {},
    serviceUuids: [TankLinkUuids.service],
    rssi: jitter(world.pumpRssi(p), 4),
  );

  BmScanAdvertisement _tankAd(TankSensorSim t) {
    final name = '${TankLinkUuids.tankAdvNamePrefix}${t.serial}';
    return BmScanAdvertisement(
      remoteId: DeviceIdentifier(macId(t.id)),
      platformName: name,
      advName: name,
      connectable: true,
      txPowerLevel: null,
      appearance: null,
      manufacturerData: {TankLinkUuids.tankMfgCompanyId: [...t.id]},
      serviceData: const {},
      serviceUuids: [TankLinkUuids.service],
      rssi: jitter(-70, 4),
    );
  }

  bool _matches(BmScanAdvertisement a, BmScanSettings s) {
    if (s.withServices.isNotEmpty &&
        !s.withServices.any(a.serviceUuids.contains)) {
      return false;
    }
    if (s.withRemoteIds.isNotEmpty && !s.withRemoteIds.contains(a.remoteId.str)) {
      return false;
    }
    if (s.withNames.isNotEmpty && !s.withNames.contains(a.advName)) {
      return false;
    }
    if (s.withKeywords.isNotEmpty &&
        !s.withKeywords.any((k) => (a.advName ?? '').contains(k))) {
      return false;
    }
    if (s.withMsd.isNotEmpty &&
        !s.withMsd.any((m) => a.manufacturerData.containsKey(m.manufacturerId))) {
      return false;
    }
    return true;
  }

  // ---- Connections ----

  @override
  Future<bool> connect(BmConnectRequest request) async {
    final id = request.remoteId.str;
    if (_links.containsKey(id)) return false;
    final pump = world.pumps.where((p) => p.remoteId == id).firstOrNull;
    final tank = world.tanks.where((t) => macId(t.id) == id).firstOrNull;
    if (pump != null && pump.advertising) {
      _later(() {
        if (!pump.advertising) {
          _connectFailed(id);
          return;
        }
        final link = _PumpLink(this, id, pump);
        _links[id] = link;
        _conn.add(_state(id, BmConnectionStateEnum.connected));
      }, 350);
    } else if (tank != null && tank.bleOpen && !tank.outOfRange) {
      _later(() {
        final link = _TankLink(this, id, tank);
        _links[id] = link;
        tank.bleConnections++;
        _conn.add(_state(id, BmConnectionStateEnum.connected));
      }, 350);
    } else {
      // Nothing answers: Android gives up with its usual 133.
      _later(() => _connectFailed(id), 2500);
    }
    return true;
  }

  void _connectFailed(String id) => _conn.add(
    BmConnectionStateResponse(
      remoteId: DeviceIdentifier(id),
      connectionState: BmConnectionStateEnum.disconnected,
      disconnectReasonCode: 133,
      disconnectReasonString: 'ANDROID_SPECIFIC_ERROR',
    ),
  );

  BmConnectionStateResponse _state(String id, BmConnectionStateEnum s) =>
      BmConnectionStateResponse(
        remoteId: DeviceIdentifier(id),
        connectionState: s,
        disconnectReasonCode: s == BmConnectionStateEnum.connected ? null : 0,
        disconnectReasonString: s == BmConnectionStateEnum.connected ? null : 'SUCCESS',
      );

  @override
  Future<bool> disconnect(BmDisconnectRequest request) async {
    final id = request.remoteId.str;
    final link = _links.remove(id);
    if (link == null) return false;
    link.close();
    _later(() => _conn.add(_state(id, BmConnectionStateEnum.disconnected)));
    return true;
  }

  /// The device hung up (restart, power cut, out of range, a drop).
  void dropLink(String id, {int code = 19, String why = 'REMOTE_USER_TERMINATED_CONNECTION'}) {
    final link = _links.remove(id);
    if (link == null) return;
    link.close();
    _later(
      () => _conn.add(
        BmConnectionStateResponse(
          remoteId: DeviceIdentifier(id),
          connectionState: BmConnectionStateEnum.disconnected,
          disconnectReasonCode: code,
          disconnectReasonString: why,
        ),
      ),
    );
  }

  /// Drop the links to pumps and tanks that went away (out of range).
  void checkLinks() {
    for (final e in [..._links.entries]) {
      if (!e.value.reachable) {
        dropLink(e.key, code: 8, why: 'LINK_SUPERVISION_TIMEOUT');
      }
    }
  }

  @override
  Future<bool> requestMtu(BmMtuChangeRequest request) async {
    final id = request.remoteId.str;
    if (!_links.containsKey(id)) return false;
    _later(
      () => _mtu.add(
        BmMtuChangedResponse(
          remoteId: request.remoteId,
          mtu: request.mtu > 512 ? 512 : request.mtu,
        ),
      ),
    );
    return true;
  }

  @override
  Future<bool> requestConnectionPriority(BmConnectionPriorityRequest request) async =>
      _links.containsKey(request.remoteId.str);

  @override
  Future<bool> readRssi(BmReadRssiRequest request) async {
    final link = _links[request.remoteId.str];
    if (link == null) return false;
    _later(
      () => _rssi.add(
        BmReadRssiResult(
          remoteId: request.remoteId,
          rssi: jitter(link.rssi, 3),
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      ),
    );
    return true;
  }

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    final link = _links[request.remoteId.str];
    if (link == null) return false;
    final id = request.remoteId;
    final chrs = [
      for (final c in link.characteristics)
        BmBluetoothCharacteristic(
          remoteId: id,
          primaryServiceUuid: null,
          serviceUuid: TankLinkUuids.service,
          characteristicUuid: c.uuid,
          instanceId: 0,
          descriptors: [
            if (c.notify)
              BmBluetoothDescriptor(
                remoteId: id,
                primaryServiceUuid: null,
                serviceUuid: TankLinkUuids.service,
                characteristicUuid: c.uuid,
                instanceId: 0,
                descriptorUuid: _cccd,
              ),
          ],
          properties: BmCharacteristicProperties(
            broadcast: false,
            read: c.read,
            writeWithoutResponse: c.writeNoResponse,
            write: c.write,
            notify: c.notify,
            indicate: false,
            authenticatedSignedWrites: false,
            extendedProperties: false,
            notifyEncryptionRequired: false,
            indicateEncryptionRequired: false,
          ),
        ),
    ];
    _later(
      () => _services.add(
        BmDiscoverServicesResult(
          remoteId: id,
          services: [
            BmBluetoothService(
              remoteId: id,
              primaryServiceUuid: null,
              serviceUuid: TankLinkUuids.service,
              characteristics: chrs,
            ),
          ],
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      ),
      60,
    );
    return true;
  }

  @override
  Future<bool> readCharacteristic(BmReadCharacteristicRequest request) async {
    final link = _links[request.remoteId.str];
    if (link == null) return false;
    final (status, value) = link.read(request.characteristicUuid);
    _later(
      () => _received.add(
        BmCharacteristicData(
          remoteId: request.remoteId,
          primaryServiceUuid: request.primaryServiceUuid,
          serviceUuid: request.serviceUuid,
          characteristicUuid: request.characteristicUuid,
          instanceId: request.instanceId,
          value: status == 0 ? value : const [],
          success: status == 0,
          errorCode: status,
          errorString: _gattError(status),
        ),
      ),
    );
    return true;
  }

  @override
  Future<bool> writeCharacteristic(BmWriteCharacteristicRequest request) async {
    final link = _links[request.remoteId.str];
    if (link == null) return false;
    final noResponse = request.writeType == BmWriteType.withoutResponse;
    final status = link.write(request.characteristicUuid, request.value);
    final ok = noResponse || status == 0;
    _later(
      () {
        _written.add(
          BmCharacteristicData(
            remoteId: request.remoteId,
            primaryServiceUuid: request.primaryServiceUuid,
            serviceUuid: request.serviceUuid,
            characteristicUuid: request.characteristicUuid,
            instanceId: request.instanceId,
            value: request.value,
            success: ok,
            errorCode: ok ? 0 : status,
            errorString: ok ? 'GATT_SUCCESS' : _gattError(status),
          ),
        );
        link.afterWrite(request.characteristicUuid);
      },
      request.characteristicUuid == TankLinkUuids.otaData ? 4 : 15,
    );
    return true;
  }

  @override
  Future<bool> setNotifyValue(BmSetNotifyValueRequest request) async {
    final link = _links[request.remoteId.str];
    if (link == null) return false;
    final chr = link.characteristics
        .where((c) => c.uuid == request.characteristicUuid)
        .firstOrNull;
    if (chr == null || !chr.notify) return false;
    if (request.enable) {
      link.subscribed.add(request.characteristicUuid);
    } else {
      link.subscribed.remove(request.characteristicUuid);
    }
    _later(
      () => _descWritten.add(
        BmDescriptorData(
          remoteId: request.remoteId,
          primaryServiceUuid: request.primaryServiceUuid,
          serviceUuid: request.serviceUuid,
          characteristicUuid: request.characteristicUuid,
          instanceId: request.instanceId,
          descriptorUuid: _cccd,
          value: request.enable ? const [1, 0] : const [0, 0],
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      ),
    );
    return true;
  }

  /// A notification from the device on [chr].
  void notifyValue(String id, Guid chr, List<int> value) {
    final link = _links[id];
    if (link == null || !link.subscribed.contains(chr)) return;
    _received.add(
      BmCharacteristicData(
        remoteId: DeviceIdentifier(id),
        primaryServiceUuid: null,
        serviceUuid: TankLinkUuids.service,
        characteristicUuid: chr,
        instanceId: 0,
        value: value,
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
  }

  /// ATT error codes, as Android names them.
  static String _gattError(int code) => switch (code) {
    0 => 'GATT_SUCCESS',
    0x02 => 'GATT_READ_NOT_PERMITTED',
    0x03 => 'GATT_WRITE_NOT_PERMITTED',
    0x05 => 'GATT_INSUFFICIENT_AUTHENTICATION',
    0x0d => 'GATT_INVALID_ATTRIBUTE_LENGTH',
    0x0e => 'GATT_UNLIKELY',
    0x11 => 'GATT_INSUFFICIENT_RESOURCES',
    _ => 'UNKNOWN_GATT_ERROR ($code)',
  };
}

/// "AA:BB:CC:DD:EE:FF" for a 6-byte id: the demo devices' Bluetooth address.
String macId(List<int> id) => [
  for (final b in id) b.toRadixString(16).padLeft(2, '0').toUpperCase(),
].join(':');

class _Chr {
  const _Chr(
    this.uuid, {
    this.read = false,
    this.write = false,
    this.writeNoResponse = false,
    this.notify = false,
  });

  final Guid uuid;
  final bool read;
  final bool write;
  final bool writeNoResponse;
  final bool notify;
}

abstract class _Link {
  _Link(this.ble, this.id);

  final DemoBle ble;
  final String id;
  final subscribed = <Guid>{};

  String get name;
  int get rssi;
  bool get reachable;
  List<_Chr> get characteristics;

  /// (ATT status, value).
  (int, List<int>) read(Guid chr);

  /// ATT status.
  int write(Guid chr, List<int> value);
  void afterWrite(Guid chr) {}
  void close();
}

/// A connection to a pretend pump: one API session, like a NimBLE
/// connection in gatt_svr.c.
class _PumpLink extends _Link {
  _PumpLink(super.ble, super.id, this.pump) {
    session = SimSession(
      wifi: false,
      onNotify: (chr, value) => ble.notifyValue(id, _uuid(chr), value),
      onDrop: () => ble.dropLink(id),
    );
    pump.openSession(session);
  }

  final PumpSim pump;
  late final SimSession session;
  Uint8List? _pairToken;

  static Guid _uuid(int chr) => Guid(
    '7f1a00${chr.toRadixString(16).padLeft(2, '0')}-ac01-4c8c-9b2e-74616e6b6c6e',
  );

  static int _chrId(Guid g) => int.parse(g.str128.substring(6, 8), radix: 16);

  static final _chrs = [
    _Chr(TankLinkUuids.info, read: true),
    _Chr(TankLinkUuids.pair, write: true, notify: true),
    _Chr(TankLinkUuids.auth, read: true, write: true),
    _Chr(TankLinkUuids.state, read: true, notify: true),
    _Chr(TankLinkUuids.cmd, write: true),
    _Chr(TankLinkUuids.settings, read: true, write: true, notify: true),
    _Chr(TankLinkUuids.otaCtrl, write: true),
    _Chr(TankLinkUuids.otaData, write: true, writeNoResponse: true),
    _Chr(TankLinkUuids.otaStatus, read: true, notify: true),
    _Chr(TankLinkUuids.tank, read: true, notify: true),
    _Chr(TankLinkUuids.sched, read: true, write: true, notify: true),
    _Chr(TankLinkUuids.tanks, read: true, notify: true),
    _Chr(TankLinkUuids.sensors, read: true, notify: true),
    _Chr(TankLinkUuids.history, read: true, write: true, notify: true),
    _Chr(TankLinkUuids.battery, read: true, notify: true),
    _Chr(TankLinkUuids.wifi, read: true, write: true, notify: true),
    _Chr(TankLinkUuids.alertKey, read: true),
    _Chr(TankLinkUuids.alertLog, read: true, notify: true),
    _Chr(TankLinkUuids.buzzer, read: true, write: true, notify: true),
    _Chr(TankLinkUuids.autoFill, read: true, write: true, notify: true),
  ];

  @override
  String get name => pump.advName;
  @override
  int get rssi => ble.world.pumpRssi(pump);
  @override
  bool get reachable => pump.advertising && ble.world.pumpInRange(pump);
  @override
  List<_Chr> get characteristics => _chrs;

  /// pump_api errors → ATT errors (gatt_svr.c att_error).
  static int _att(int status, {required bool read}) => switch (status) {
    ApiStatus.ok => 0,
    ApiStatus.notAuth => read ? 0x02 : 0x03,
    ApiStatus.len => 0x0d,
    ApiStatus.noMem => 0x11,
    _ => 0x0e,
  };

  @override
  (int, List<int>) read(Guid chr) {
    final (status, value) = pump.read(session, _chrId(chr));
    return (_att(status, read: true), value);
  }

  @override
  int write(Guid chr, List<int> value) {
    if (chr == TankLinkUuids.pair) {
      if (!pump.pairingOpen) return 0x03; // hold the button 5 s first
      final (status, token) = pump.claim(session);
      if (status == ApiStatus.noMem) return 0x11;
      if (status != ApiStatus.ok) return 0x0e;
      _pairToken = token;
      return 0;
    }
    return _att(pump.write(session, _chrId(chr), value), read: false);
  }

  @override
  void afterWrite(Guid chr) {
    final token = _pairToken;
    if (chr == TankLinkUuids.pair && token != null) {
      _pairToken = null;
      ble.notifyValue(id, TankLinkUuids.pair, token);
    }
  }

  @override
  void close() => pump.closeSession(session);
}

/// A connection to a pretend tank sensor (tank_gatt.c): Info, Auth and
/// the OTA characteristics, for updates from the app.
class _TankLink extends _Link {
  _TankLink(super.ble, super.id, this.tank);

  final TankSensorSim tank;
  Uint8List _nonce = randomBytes(16);
  bool _authed = false;

  int _state = TankLinkUuids.otaStIdle;
  int _err = 0;
  int _offset = 0;
  int _size = 0;
  List<int> _sha = const [];
  bool _active = false;
  BytesBuilder _buf = BytesBuilder(copy: false);

  static final _chrs = [
    _Chr(TankLinkUuids.info, read: true),
    _Chr(TankLinkUuids.auth, read: true, write: true),
    _Chr(TankLinkUuids.otaCtrl, write: true),
    _Chr(TankLinkUuids.otaData, write: true, writeNoResponse: true),
    _Chr(TankLinkUuids.otaStatus, read: true, notify: true),
  ];

  @override
  String get name => '${TankLinkUuids.tankAdvNamePrefix}${tank.serial}';
  @override
  int get rssi => -70;
  @override
  bool get reachable => !tank.outOfRange;
  @override
  List<_Chr> get characteristics => _chrs;

  List<int> get _status {
    final out = [_state, _err];
    putU32(out, _offset);
    return out;
  }

  void _notifyStatus() => ble.notifyValue(id, TankLinkUuids.otaStatus, _status);

  @override
  (int, List<int>) read(Guid chr) {
    if (chr == TankLinkUuids.info) {
      return (0, [1, 1, tank.hwRev, 1, ...tank.id, ...tank.fw]);
    }
    if (chr == TankLinkUuids.auth) return (0, _nonce);
    if (chr == TankLinkUuids.otaStatus) return (0, _status);
    return (0x0e, const []);
  }

  void _setErr(int e) {
    _err = e;
    _state = TankLinkUuids.otaStErr;
    _notifyStatus();
  }

  void _cleanup({required bool keepErr}) {
    _active = false;
    _offset = 0;
    _size = 0;
    _buf = BytesBuilder(copy: false);
    if (!keepErr) {
      _err = 0;
      _state = TankLinkUuids.otaStIdle;
    }
  }

  @override
  int write(Guid chr, List<int> value) {
    if (chr == TankLinkUuids.auth) {
      if (value.length != 16) return 0x0d;
      final key = tank.key;
      _authed = key != null && sameBytes(authAnswer(otaToken(key), _nonce), value);
      _nonce = randomBytes(16);
      return _authed ? 0 : 0x05;
    }
    if (chr == TankLinkUuids.otaCtrl) {
      if (value.isEmpty || value.length > 37) return 0x0d;
      int err;
      switch (value[0]) {
        case TankLinkUuids.otaOpStart:
          if (value.length != 37) return 0x0d;
          err = _start(getU32(value, 1), value.sublist(5));
        case TankLinkUuids.otaOpAbort:
          _cleanup(keepErr: false);
          err = 0;
        case TankLinkUuids.otaOpFinish:
          err = _finish();
        default:
          return 0x0e;
      }
      _notifyStatus();
      return err == 0 ? 0 : 0x0e;
    }
    if (chr == TankLinkUuids.otaData) {
      if (value.length < 5 || value.length > 512) return 0x0d;
      return _write(getU32(value, 0), value.sublist(4)) == 0 ? 0 : 0x0e;
    }
    return 0x0e;
  }

  int _start(int size, List<int> sha) {
    if (_active || _state == TankLinkUuids.otaStRebooting) return 7;
    if (!_authed) {
      _setErr(1);
      return 1;
    }
    if (size < 1024 || size > 0x1C0000 - 0x20) {
      _setErr(3);
      return 3;
    }
    _cleanup(keepErr: false);
    _size = size;
    _sha = sha;
    _active = true;
    _state = TankLinkUuids.otaStReady;
    return 0;
  }

  int _write(int offset, List<int> data) {
    if (!_active) {
      _setErr(6);
      return 6;
    }
    if (offset != _offset || _offset + data.length > _size) {
      _cleanup(keepErr: true);
      _setErr(3);
      return 3;
    }
    _buf.add(data);
    _offset += data.length;
    _state = TankLinkUuids.otaStWriting;
    if (_offset & 0xfff == 0 || _offset == _size) _notifyStatus();
    return 0;
  }

  int _finish() {
    if (!_active) {
      _setErr(6);
      return 6;
    }
    if (_offset != _size) {
      _cleanup(keepErr: true);
      _setErr(3);
      return 3;
    }
    final image = _buf.takeBytes();
    if (!sameBytes(sha256.convert(image).bytes, _sha)) {
      _cleanup(keepErr: true);
      _setErr(5);
      return 5;
    }
    final version = imageVersion(image);
    if (version == null) {
      _cleanup(keepErr: true);
      _setErr(4);
      return 4;
    }
    _active = false;
    _state = TankLinkUuids.otaStVerifyOk;
    _notifyStatus();
    _state = TankLinkUuids.otaStRebooting;
    _notifyStatus();
    Timer(const Duration(milliseconds: 1500), () {
      tank.fw = version;
      tank.bleUntil = null;
      ble.dropLink(id);
      // Back from the restart, it reports to its pump with the new version.
      tank.nextSend = DateTime.now().add(const Duration(seconds: 3));
      ble.world.changed();
    });
    return 0;
  }

  @override
  void close() {
    _cleanup(keepErr: false);
    tank.bleConnections = (tank.bleConnections - 1).clamp(0, 99);
  }
}
