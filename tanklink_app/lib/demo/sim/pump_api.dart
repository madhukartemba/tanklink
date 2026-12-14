part of 'pump_sim.dart';

/// The demo pump's API: one read and one write per characteristic, as
/// `pump_api.c`, with the byte layouts of `gatt_payloads.c`. Both demo
/// transports (Bluetooth and Wi-Fi) call these.

enum _Job { none, check, install }

/// OTA session (pump_ota.c).
class _OtaRun {
  int state = TankLinkUuids.otaStIdle;
  int err = 0;
  int offset = 0;
  int size = 0;
  Uint8List sha = Uint8List(32);
  SimSession? owner;
  bool active = false;
  BytesBuilder buf = BytesBuilder(copy: false);
  DateTime lastActivity = DateTime.now();
}

abstract final class _OtaErr {
  static const ok = 0;
  static const notAuth = 1;
  static const pumpOn = 2;
  static const badParam = 3;
  static const flash = 4;
  static const hash = 5;
  static const state = 6;
  static const busy = 7;
}

/// The update found by the last check (pump_update.c).
class _Offer {
  _Offer(this.version, this.url, this.size, this.sha);

  final List<int> version;
  final String url;
  final int size;
  final Uint8List sha;
}

class _UpdateRun {
  _Job job = _Job.none;
  int checkResult = 0; // 0 never, 1 ok, 2 no internet, 3 error
  _Offer? offer;
  DateTime? lastOk;
  DateTime? nextCheck;
  Duration retry = const Duration(minutes: 15);
  List<int> overnight = const [0, 0, 0];
}

/// Wi-Fi (pump_wifi.c): 0 off, 1 connecting, 2 connected, 3 wrong
/// password, 4 not found.
class _WifiRun {
  int state = 0;
  int rssi = 0;
  bool scanning = false;
  List<SimNetwork> scan = const [];
  Timer? timer;
}

const _updateServer = 'https://tanklink.madhukartemba.in';

extension PumpApi on PumpSim {
  // ---- Sessions ----

  void openSession(SimSession s) {
    sessions.add(s);
  }

  /// The phone hung up (or the pump dropped it).
  void closeSession(SimSession s) {
    if (!sessions.remove(s)) return;
    if (_ota.owner == s && _ota.active) {
      _otaCleanup(keepErr: false);
      notify(Chr.otaStatus);
    }
  }

  /// Unpair: Bluetooth links stay but are signed out; Wi-Fi clients are cut
  /// (their session key is useless now).
  void _signOutEveryone() {
    for (final s in [...sessions]) {
      s.signOut();
      if (s.wifi) _drop(s);
    }
  }

  void _dropOthers(SimSession keep) {
    for (final s in [...sessions]) {
      if (s != keep) _drop(s);
    }
  }

  // ---- Reads ----

  /// [chr]'s value for [s]: (status, bytes).
  (int, List<int>) read(SimSession s, int chr) {
    final public = chr == Chr.info ||
        chr == Chr.auth ||
        chr == Chr.state ||
        chr == Chr.settings ||
        chr == Chr.otaStatus;
    if (!public && !s.authed) return (ApiStatus.notAuth, const []);
    switch (chr) {
      case Chr.info:
        return (ApiStatus.ok, _infoPayload(s.authed));
      case Chr.auth:
        return (ApiStatus.ok, s.nonce);
      case Chr.wifi:
        return (
          ApiStatus.ok,
          s.wifiPage == 0xFF ? _wifiStatusPayload() : _wifiScanPayload(s.wifiPage),
        );
      case Chr.history:
        return (ApiStatus.ok, _historyPayload(s.historyStart));
      case Chr.alertKey:
        alertKey ??= randomBytes(16);
        _save();
        return (ApiStatus.ok, alertKey!);
      case Chr.pair:
      case Chr.cmd:
      case Chr.otaCtrl:
      case Chr.otaData:
        return (ApiStatus.refused, const []);
      default:
        return (ApiStatus.ok, _payload(chr));
    }
  }

  /// The value every notification of [chr] carries.
  List<int> _notifyPayload(int chr, SimSession s) => switch (chr) {
    Chr.history => _historyPayload(0),
    Chr.wifi => _wifiStatusPayload(),
    _ => _payload(chr),
  };

  List<int> _payload(int chr) => switch (chr) {
    Chr.state => [on ? 1 : 0],
    Chr.settings => _settingsPayload(),
    Chr.otaStatus => _otaStatusPayload(),
    Chr.tank => _tankPayload(),
    Chr.sched => _schedPayload(),
    Chr.tanks => _tanksPayload(),
    Chr.sensors => _sensorsPayload(),
    Chr.battery => _batteryPayload(),
    Chr.alertLog => _alertLogPayload(),
    Chr.buzzer => _buzzerPayload(),
    Chr.autoFill => _autoFillPayload(),
    _ => const [],
  };

  List<int> _infoPayload(bool authed) {
    var flags = 0;
    if (pairingOpen) flags |= 0x01;
    if (authed) flags |= 0x02;
    final out = <int>[
      TankLinkUuids.protoMajor,
      12,
      hwRev,
      paired ? 1 : 0,
      flags,
      ...deviceId,
      ...fw,
    ];
    putU32(out, runSeconds);
    return out;
  }

  List<int> _settingsPayload() {
    final out = <int>[];
    putU32(out, runSeconds);
    out
      ..addAll(serial.codeUnits)
      ..add(0)
      ..add(led)
      ..add(starterType);
    putU16(out, pulseMs);
    putU16(out, flowDlpm);
    putU16(out, watts);
    putU16(out, priceCenti);
    out
      ..addAll([...currency, 0, 0, 0, 0].sublist(0, 4))
      ..add(autoUpdate ? 1 : 0);
    final n = utf8.encode(name);
    out.addAll([...n, ...List.filled(TankLinkUuids.pumpNameMax - n.length, 0)]);
    putU16(out, tankBeatSec);
    out.add(flowFlags);
    putU16(out, flowPrimeSec);
    putU16(out, flowLastArrival ?? TankLinkUuids.flowArrivalNone);
    return out;
  }

  List<int> _otaStatusPayload() {
    final out = [_ota.state, _ota.err];
    putU32(out, _ota.offset);
    return out;
  }

  /// The selected tank's sensor flags as the app reads them
  /// (lora_link_tank_flags): bit 0 full, bit 1 almost empty.
  int _activeFlags() {
    final node = activeNode;
    if (node == PumpSim.nodeNone) return 0;
    final raw = nodes[node]!.flags;
    var out = raw & (TankLinkUuids.tankFlagBtn | TankLinkUuids.tankFlagPairing);
    if (slotFull(active)) out |= TankLinkUuids.tankFlagFull;
    if (nodes[node]!.mode == TankLinkUuids.sensorModeEmpty && raw & 0x02 == 0) {
      out |= TankLinkUuids.tankFlagEmpty;
    }
    return out;
  }

  List<int> _tankPayload() {
    final out = List<int>.filled(TankLinkUuids.tankStatusLen, 0);
    final nodeIx = activeNode;
    final node = nodeIx == PumpSim.nodeNone ? null : nodes[nodeIx];
    void u16(int at, int v) {
      out[at] = v & 0xff;
      out[at + 1] = (v >> 8) & 0xff;
    }

    void u32(int at, int v) {
      for (var i = 0; i < 4; i++) {
        out[at + i] = (v >> (8 * i)) & 0xff;
      }
    }

    out[0] = node != null ? 1 : 0;
    out[1] = tankPairingOpen ? 1 : 0;
    if (node != null) {
      out.setRange(2, 8, node.mac);
      out.setRange(8, 11, node.fw);
      out[11] = _activeFlags();
      out[12] = node.bat;
      out[13] = nodeOnline(nodeIx) ? 1 : 0;
      u16(14, ageSec(nodeIx));
      out[16] = node.heard ? i8(node.rssi) : 0;
      out[17] = node.heard ? i8(node.snr) : 0;
      out.setRange(19, 35, node.token);
      out[TankLinkUuids.tankStatusHwRevAt] = node.hwRev;
      out[TankLinkUuids.tankStatusFaultAt] = node.fault;
    } else {
      u16(14, 0xFFFF);
    }
    out[18] = lastError;
    final ev = interrupt;
    if (ev != null) {
      const at = TankLinkUuids.tankStatusInterruptAt;
      out[at] = ev.reason;
      u32(at + 1, ev.startedLocal);
      u32(at + 5, ev.lastSeenLocal);
      u32(at + 9, ev.backLocal);
      u32(at + 13, ev.ranSec);
    }
    var pumpFlags = 0;
    if (clockLostPower) pumpFlags |= TankLinkUuids.tankStatusClockLost;
    if (slotUnconfirmedFull(active)) {
      pumpFlags |= TankLinkUuids.tankStatusTankWasFull;
    }
    out[TankLinkUuids.tankStatusPumpFlagsAt] = pumpFlags;
    u32(TankLinkUuids.tankStatusBootIdAt, bootId);
    u16(
      TankLinkUuids.tankStatusStaleAt,
      staleSec(nodeIx == PumpSim.nodeNone ? PumpSim.nodeMax : nodeIx),
    );
    return out;
  }

  List<int> _schedPayload() {
    final now = localNow;
    final out = <int>[
      now != null ? 1 : 0,
      now?.hour ?? 0,
      now?.minute ?? 0,
      schedules.length,
      for (final s in schedules) ...[s.$1 ? 1 : 0, s.$2, s.$3, s.$4],
    ];
    // Clock flags: bit 0 = RTC present, bit 1 = it holds a trusted time.
    out.add(0x01 | (rtcTrusted ? 0x02 : 0));
    return out;
  }

  List<int> _tanksPayload() {
    final out = <int>[active, 0];
    var count = 0;
    for (var i = 0; i < PumpSim.slotMax; i++) {
      final s = slots[i];
      if (s == null) continue;
      final name = s.name.codeUnits.take(TankLinkUuids.tankNameLen - 1).toList();
      out
        ..addAll([i, s.sensor, s.node, s.autoOff])
        ..addAll([...name, ...List.filled(TankLinkUuids.tankNameLen - name.length, 0)]);
      count++;
    }
    out[1] = count;
    out.add(autoFillSlot);
    return out;
  }

  List<int> _sensorsPayload() {
    final entries = <int>[];
    final faults = <int>[];
    final beats = <int>[];
    var count = 0;
    for (var n = 0; n < PumpSim.nodeMax; n++) {
      final node = nodes[n];
      if (node == null) continue;
      entries
        ..add(n)
        ..addAll(node.mac)
        ..addAll([node.mode, node.flags, node.bat, nodeOnline(n) ? 1 : 0]);
      putU16(entries, ageSec(n));
      entries
        ..add(node.heard ? i8(node.rssi) : 0)
        ..add(node.heard ? i8(node.snr) : 0)
        ..addAll(node.fw)
        ..add(node.hwRev)
        ..addAll(node.token);
      faults.add(node.fault);
      putU16(beats, node.beatSec);
      putU16(beats, staleSec(n));
      count++;
    }
    return [count, PumpSim.nodeMax, ...entries, ...faults, ...beats];
  }

  List<int> _historyPayload(int start) {
    final out = <int>[history.length, start, 0];
    var count = 0;
    for (var i = start;
        count < TankLinkUuids.historyPage && i < history.length;
        i++, count++) {
      final f = history[i];
      putU32(out, f.startedLocal);
      putU32(out, f.ranSec);
      out.addAll([f.slot, f.startedBy, f.stoppedBy, 0]);
    }
    out[2] = count;
    return out;
  }

  List<int> _batteryPayload() {
    final out = <int>[0];
    var count = 0;
    for (var n = 0; n < PumpSim.nodeMax; n++) {
      if (nodes[n] == null) continue;
      final days = batteryLog[n] ?? const [];
      out
        ..add(n)
        ..add(days.length);
      for (final d in days) {
        putU16(out, d.$1);
        out.addAll([d.$2, d.$3]);
      }
      count++;
    }
    out[0] = count;
    return out;
  }

  List<int> _alertLogPayload() {
    final out = <int>[alertLog.length];
    for (final a in alertLog) {
      out.addAll([a.seq, a.type, a.arg]);
      putU16(out, DateTime.now().difference(a.raisedAt).inMinutes.clamp(0, 0xFFFE));
    }
    return out;
  }

  List<int> _buzzerPayload() => [
    buzzFlags,
    buzzEvents & 0xff,
    buzzEvents >> 8,
    ...buzzSounds,
    quietStart ~/ 60,
    quietStart % 60,
    quietEnd ~/ 60,
    quietEnd % 60,
  ];

  List<int> _autoFillPayload() {
    final out = <int>[afState, autoFillSlot];
    putU16(out, afWait);
    out.addAll([afFlags, afGap, afWindows.length]);
    for (final w in afWindows) {
      out.addAll([
        w.enabled ? 1 : 0,
        w.days,
        w.start ~/ 60,
        w.start % 60,
        w.end ~/ 60,
        w.end % 60,
      ]);
    }
    return out;
  }

  List<int> _wifiStatusPayload() {
    final ssid = utf8.encode(wifiSsid ?? '');
    final ip = _wifi.state == 2 ? loopbackIp.split('.').map(int.parse).toList() : [0, 0, 0, 0];
    final out = <int>[
      _wifi.state,
      i8(_wifi.state == 2 ? _wifi.rssi : 0),
      ...ip,
      ssid.length,
      ...ssid,
    ];
    final offer = _upd.offer;
    out
      ..add(_updateState)
      ..add(_upd.checkResult)
      ..addAll(offer?.version ?? const [0, 0, 0])
      ..addAll(_upd.overnight);
    final lastOk = _upd.lastOk;
    putU16(
      out,
      lastOk == null ? 0xFFFF : DateTime.now().difference(lastOk).inMinutes.clamp(0, 0xFFFE),
    );
    putU32(out, offer?.size ?? 0);
    return out;
  }

  List<int> _wifiScanPayload(int page) {
    final total = _wifi.scan.length;
    final first = page * TankLinkUuids.wifiScanPage;
    final out = <int>[_wifi.scanning ? 1 : 0, total, 0];
    var count = 0;
    for (var i = first; i < total && count < TankLinkUuids.wifiScanPage; i++, count++) {
      final net = _wifi.scan[i];
      final ssid = utf8.encode(net.ssid);
      out
        ..add(ssid.length)
        ..addAll(ssid)
        ..add(i8(jitter(net.rssi, 3)))
        ..add(net.auth);
    }
    out[2] = count;
    return out;
  }

  // ---- Writes ----

  /// A write to [chr]; the status the phone gets back.
  int write(SimSession s, int chr, List<int> data) {
    final public = chr == Chr.auth || chr == Chr.otaCtrl || chr == Chr.otaData;
    if (!public && !s.authed) return ApiStatus.notAuth;
    switch (chr) {
      case Chr.auth:
        return _writeAuth(s, data);
      case Chr.cmd:
        if (data.isEmpty || data.length > 1 + TankLinkUuids.pumpNameMax) {
          return ApiStatus.len;
        }
        return _runCommand(s, data);
      case Chr.settings:
        return _writeSettings(data);
      case Chr.buzzer:
        return _writeBuzzer(data);
      case Chr.autoFill:
        return _writeAutoFill(data);
      case Chr.sched:
        if (data.isEmpty || data.length > 2 + TankLinkUuids.schedMax * 4 + 4) {
          return ApiStatus.len;
        }
        return _writeSched(data);
      case Chr.history:
        if (data.length != 1) return ApiStatus.len;
        s.historyStart = data[0];
        return ApiStatus.ok;
      case Chr.wifi:
        if (data.isEmpty || data.length > 2 + 32 + 1 + 63) return ApiStatus.len;
        return _writeWifi(s, data);
      case Chr.otaCtrl:
        if (data.isEmpty || data.length > 1 + 4 + 32) return ApiStatus.len;
        return _writeOtaCtrl(s, data);
      case Chr.otaData:
        if (data.length < 5 || data.length > 2052) return ApiStatus.len;
        return _otaWrite(s, getU32(data, 0), data.sublist(4)) == _OtaErr.ok
            ? ApiStatus.ok
            : ApiStatus.refused;
      default:
        return ApiStatus.refused;
    }
  }

  int _writeAuth(SimSession s, List<int> data) {
    if (data.length != 16) return ApiStatus.len;
    final phone = _checkAuth(s.nonce, data);
    if (phone >= 0) s.authNonce = Uint8List.fromList(s.nonce);
    s.nonce = randomBytes(16);
    s.authed = phone >= 0;
    s.phone = phone;
    if (phone >= 0) _buzz(TankLinkUuids.buzzEventPhone);
    return phone >= 0 ? ApiStatus.ok : ApiStatus.notAuth;
  }

  int _refusedIf(bool failed) => failed ? ApiStatus.refused : ApiStatus.ok;

  void _notifyTankChange() {
    _onActiveChanged();
    notify(Chr.tank);
    notify(Chr.tanks);
    notify(Chr.sensors);
  }

  int _nodeFromId(List<int> body, int at) {
    if (body.length < at + 6) return -1;
    return nodeIndexOf(body.sublist(at, at + 6));
  }

  int _runCommand(SimSession s, List<int> body) {
    switch (body[0]) {
      case 0x00:
        setPump(false, TankLinkUuids.causeApp);
        return ApiStatus.ok;

      case 0x01:
        setPump(
          true,
          TankLinkUuids.causeApp,
          confirmed: body.length >= 2 && body[1] == TankLinkUuids.cmdOnConfirm,
        );
        return ApiStatus.ok;

      case TankLinkUuids.cmdRenamePump:
        var raw = body.sublist(1);
        while (raw.isNotEmpty && raw.first == 0x20) {
          raw = raw.sublist(1);
        }
        while (raw.isNotEmpty && raw.last == 0x20) {
          raw = raw.sublist(0, raw.length - 1);
        }
        if (raw.isEmpty || raw.length > TankLinkUuids.pumpNameMax) {
          return ApiStatus.refused;
        }
        if (raw.any((c) => c < 0x20 || c == 0x7f)) return ApiStatus.refused;
        try {
          name = utf8.decode(raw);
        } on FormatException {
          return ApiStatus.refused;
        }
        notify(Chr.settings);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankUpdateSec:
        if (body.length < 3) return ApiStatus.len;
        final sec = getU16(body, 1);
        if (sec < TankLinkUuids.tankUpdateMinSec ||
            sec > TankLinkUuids.tankUpdateMaxSec) {
          return ApiStatus.refused;
        }
        tankBeatSec = sec;
        notify(Chr.settings);
        _pollOnline();
        notify(Chr.tank);
        notify(Chr.sensors);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdFlowCheck:
        if (body.length < 1 + TankLinkUuids.flowCheckLen) return ApiStatus.len;
        final flags = body[1];
        final prime = getU16(body, 2);
        if (flags & ~TankLinkUuids.flowDryRun != 0 ||
            prime < TankLinkUuids.flowPrimeMinSec ||
            prime > TankLinkUuids.flowPrimeMaxSec) {
          return ApiStatus.refused;
        }
        flowFlags = flags;
        flowPrimeSec = prime;
        notify(Chr.settings);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdTestAlert:
        _raiseAlert(TankLinkUuids.alertTest, 0xFF);
        return ApiStatus.ok;

      case TankLinkUuids.cmdUpdateCheck:
        return _refusedIf(!requestUpdateCheck());

      case TankLinkUuids.cmdUpdateInstall:
        return _refusedIf(!requestInstall());

      case TankLinkUuids.cmdUpdateDismiss:
        _upd.overnight = const [0, 0, 0];
        notify(Chr.wifi);
        return ApiStatus.ok;

      case TankLinkUuids.cmdUnpair:
        if (updateInProgress) return ApiStatus.refused;
        setPump(false, TankLinkUuids.causeSystem);
        blocks.add('pairing');
        for (var i = 0; i < PumpSim.phonesMax; i++) {
          phones[i] = null;
        }
        pairUntil = DateTime.now().add(const Duration(minutes: 1));
        _phonesRemoved(someRemain: false);
        _signOutEveryone();
        setPump(false, TankLinkUuids.causeSystem);
        return ApiStatus.ok;

      case TankLinkUuids.cmdPairingOpen:
        if (on || updateInProgress) return ApiStatus.refused;
        _enterPairing();
        return ApiStatus.ok;

      case TankLinkUuids.cmdPairingClose:
        _exitPairing();
        return ApiStatus.ok;

      case TankLinkUuids.cmdForgetOtherPhones:
        if (s.phone < 0 || phones[s.phone] == null) return ApiStatus.refused;
        for (var i = 0; i < PumpSim.phonesMax; i++) {
          if (i != s.phone) phones[i] = null;
        }
        _phonesRemoved(someRemain: true);
        _dropOthers(s);
        return ApiStatus.ok;

      case TankLinkUuids.cmdTestBeep:
        if (body.length < 2) return ApiStatus.len;
        if (body[1] >= TankLinkUuids.buzzSoundCount) return ApiStatus.refused;
        lastBeep = SimBeep(null, body[1], DateTime.now());
        onChanged();
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankPairStop:
        if (tankPairUntil != null) {
          tankPairUntil = null;
          notify(Chr.tank);
        }
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankPair:
        tankPairUntil = DateTime.now().add(const Duration(minutes: 1));
        _buzz(TankLinkUuids.buzzEventPairing);
        notify(Chr.tank);
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankUnpair:
        final node = _nodeFromId(body, 1);
        if (node < 0) return ApiStatus.len;
        return _refusedIf(!unpairNode(node));

      case TankLinkUuids.cmdSensorMode:
        final node = _nodeFromId(body, 1);
        if (node < 0 || body.length < 8) return ApiStatus.len;
        final mode = body[7];
        final n = nodes[node]!;
        if (mode > TankLinkUuids.sensorModeMax) return ApiStatus.refused;
        if (n.mode != mode) {
          if (n.mode == TankLinkUuids.sensorModeTwo && on) {
            final second = _findSlot(node, 1);
            if (second >= 0 && second == active) return ApiStatus.refused;
          }
          n.mode = mode;
          _normalize();
          _save();
          onSensorMode(n.mac, mode);
        }
        _notifyTankChange();
        notify(Chr.sched);
        return ApiStatus.ok;

      case TankLinkUuids.cmdFactoryReset:
        if (updateInProgress) return ApiStatus.refused;
        factoryReset();
        return ApiStatus.ok;

      case TankLinkUuids.cmdClearError:
        clearError();
        return ApiStatus.ok;

      case TankLinkUuids.cmdDismissInterrupt:
        interrupt = null;
        notify(Chr.tank);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankSelect:
        if (body.length < 2) return ApiStatus.len;
        return _refusedIf(!switchTank(body[1]));

      case TankLinkUuids.cmdTankRename:
        if (body.length < 3) return ApiStatus.len;
        final slot = body[1];
        if (slot >= PumpSim.slotMax || slots[slot] == null) return ApiStatus.refused;
        final kept = [
          for (final c in body.sublist(2))
            if (c >= 0x20 && c <= 0x7e) c,
        ].take(TankLinkUuids.tankNameLen - 1).toList();
        if (kept.isEmpty) return ApiStatus.refused;
        slots[slot]!.name = String.fromCharCodes(kept);
        notify(Chr.tanks);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankAutoFill:
        if (body.length < 3) return ApiStatus.len;
        final slot = body[1];
        final wantOn = body[2] != 0;
        if (slot >= PumpSim.slotMax || slots[slot] == null) return ApiStatus.refused;
        if (wantOn && !canAutoFill(slot)) return ApiStatus.refused;
        if (wantOn) {
          autoFillSlot = slot;
          _afArmReq = true;
        } else if (autoFillSlot == slot) {
          autoFillSlot = PumpSim.autoFillNone;
        }
        notify(Chr.tanks);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdUsage:
        if (body.length < 1 + 10) return ApiStatus.len;
        flowDlpm = getU16(body, 1);
        watts = getU16(body, 3);
        priceCenti = getU16(body, 5);
        currency = body.sublist(7, 11);
        notify(Chr.settings);
        _save();
        return ApiStatus.ok;

      case TankLinkUuids.cmdTankAutoOff:
        if (body.length < 3) return ApiStatus.len;
        final slot = body[1];
        if (slot >= PumpSim.slotMax || slots[slot] == null) return ApiStatus.refused;
        slots[slot]!.autoOff = body[2].clamp(1, TankLinkUuids.autoOffMaxMin);
        notify(Chr.tanks);
        _save();
        return ApiStatus.ok;

      default:
        return ApiStatus.refused;
    }
  }

  int _writeSettings(List<int> buf) {
    if (buf.length != 5) return ApiStatus.len;
    final newLed = buf[0];
    final starter = buf[1];
    final pulse = getU16(buf, 2);
    if (starter != starterType && on) return ApiStatus.refused;
    if (newLed < 1 ||
        newLed > 100 ||
        starter > TankLinkUuids.starterSinglePhase ||
        pulse < TankLinkUuids.relayPulseMsMin ||
        pulse > TankLinkUuids.relayPulseMsMax) {
      return ApiStatus.refused;
    }
    led = newLed;
    starterType = starter;
    pulseMs = pulse;
    autoUpdate = buf[4] != 0;
    notify(Chr.settings);
    _save();
    return ApiStatus.ok;
  }

  int _writeBuzzer(List<int> d) {
    if (d.length != 3 + TankLinkUuids.buzzEventCount + 4) return ApiStatus.len;
    final flags = d[0];
    final events = getU16(d, 1);
    final sounds = d.sublist(3, 3 + TankLinkUuids.buzzEventCount);
    final q = d.sublist(3 + TankLinkUuids.buzzEventCount);
    if (flags & ~0x07 != 0 ||
        events & ~((1 << TankLinkUuids.buzzEventCount) - 1) != 0 ||
        !windowValid(0x7f, q[0], q[1], q[2], q[3]) ||
        sounds.any((s) => s >= TankLinkUuids.buzzSoundCount)) {
      return ApiStatus.refused;
    }
    buzzFlags = flags;
    buzzEvents = events;
    buzzSounds = sounds;
    quietStart = q[0] * 60 + q[1];
    quietEnd = q[2] * 60 + q[3];
    notify(Chr.buzzer);
    _save();
    return ApiStatus.ok;
  }

  int _writeAutoFill(List<int> d) {
    if (d.isEmpty) return ApiStatus.len;
    if (d[0] == TankLinkUuids.autoFillOpArm) {
      if (d.length != 1) return ApiStatus.len;
      _afArmReq = true;
      notify(Chr.autoFill);
      return ApiStatus.ok;
    }
    if (d[0] != TankLinkUuids.autoFillOpConfig ||
        d.length < 4 ||
        d.length != 4 + d[3] * 6) {
      return ApiStatus.len;
    }
    final flags = d[1];
    final gap = d[2];
    final count = d[3];
    if (flags & ~0x03 != 0 ||
        gap < TankLinkUuids.autoFillGapMin ||
        gap > TankLinkUuids.autoFillGapMax ||
        count > TankLinkUuids.autoFillWindowMax) {
      return ApiStatus.refused;
    }
    final windows = <SimWindow>[];
    for (var i = 0; i < count; i++) {
      final p = d.sublist(4 + i * 6, 10 + i * 6);
      if (p[0] > 1 || !windowValid(p[1], p[2], p[3], p[4], p[5])) {
        return ApiStatus.refused;
      }
      windows.add(SimWindow(p[0] == 1, p[1], p[2] * 60 + p[3], p[4] * 60 + p[5]));
    }
    afFlags = flags;
    afGap = gap;
    afWindows = windows;
    notify(Chr.autoFill);
    _save();
    return ApiStatus.ok;
  }

  int _writeSched(List<int> buf) {
    final int err;
    switch (buf[0]) {
      case TankLinkUuids.schedOpSetClock:
        err = _setClock(buf);
      case TankLinkUuids.schedOpSetList:
        err = _setSchedules(buf);
      default:
        return ApiStatus.refused;
    }
    if (err == ApiStatus.ok) notify(Chr.sched);
    return err;
  }

  int _setClock(List<int> buf) {
    if (buf.length < 8) return ApiStatus.len;
    if (buf.length >= 10) {
      final v = getU16(buf, 8);
      utcOffsetMin = v >= 0x8000 ? v - 0x10000 : v;
    }
    final year = getU16(buf, 1);
    final (mo, d, h, mi, sec) = (buf[3], buf[4], buf[5], buf[6], buf[7]);
    if (year < 2020 || year > 2099 || mo < 1 || mo > 12 || d < 1 || d > 31 ||
        h > 23 || mi > 59 || sec > 59) {
      return ApiStatus.refused;
    }
    final target = DateTime(year, mo, d, h, mi, sec);
    if (target.month != mo || target.day != d) return ApiStatus.refused;
    final before = localNow;
    clockSkew = target.difference(DateTime.now());
    clockValid = true;
    rtcTrusted = true;
    if (lastError == TankLinkUuids.pumpErrRtcLost) clearError();
    final delta = before == null ? null : target.difference(before).inSeconds.abs();
    if (delta == null || delta > 300) _fired.clear();
    _save();
    return ApiStatus.ok;
  }

  int _setSchedules(List<int> buf) {
    if (buf.length < 2) return ApiStatus.len;
    final count = buf[1];
    if (count > TankLinkUuids.schedMax || buf.length < 2 + count * 4) {
      return ApiStatus.len;
    }
    final list = <(bool, int, int, int)>[];
    for (var i = 0; i < count; i++) {
      final e = buf.sublist(2 + i * 4, 6 + i * 4);
      if (e[1] > 23 || e[2] > 59 || e[3] >= PumpSim.slotMax) return ApiStatus.refused;
      if (list.any((x) => x.$2 == e[1] && x.$3 == e[2])) return ApiStatus.refused;
      list.add((e[0] != 0, e[1], e[2], e[3]));
    }
    schedules = list;
    _fired.clear();
    _save();
    return ApiStatus.ok;
  }

  // ---- Wi-Fi ----

  int _writeWifi(SimSession s, List<int> buf) {
    switch (buf[0]) {
      case TankLinkUuids.wifiOpSet:
        s.wifiPage = 0xFF;
        return _wifiSet(s, buf);
      case TankLinkUuids.wifiOpForget:
        s.wifiPage = 0xFF;
        wifiSsid = null;
        wifiPass = null;
        _wifi.timer?.cancel();
        _wifi
          ..state = 0
          ..rssi = 0;
        _save();
        notify(Chr.wifi);
        // The TCP clients go with the network, after this answer.
        Timer(const Duration(milliseconds: 300), () => onWifiChanged(null));
        return ApiStatus.ok;
      case TankLinkUuids.wifiOpScan:
        s.wifiPage = 0xFF;
        if (!_wifi.scanning) {
          _wifi
            ..scanning = true
            ..scan = const [];
          Timer(const Duration(milliseconds: 2500), () {
            if (!powered) return;
            _wifi
              ..scanning = false
              ..scan = ([...simNetworks]..sort((a, b) => b.rssi.compareTo(a.rssi)));
            onChanged();
          });
        }
        return ApiStatus.ok;
      case TankLinkUuids.wifiOpScanPage:
        if (buf.length < 2) return ApiStatus.len;
        s.wifiPage = buf[1] == 0xFF ? 0 : buf[1];
        return ApiStatus.ok;
      case TankLinkUuids.wifiOpStatus:
        s.wifiPage = 0xFF;
        return ApiStatus.ok;
      default:
        return ApiStatus.refused;
    }
  }

  int _wifiSet(SimSession s, List<int> buf) {
    if (buf.length < 3) return ApiStatus.len;
    final ssidLen = buf[1];
    if (ssidLen == 0 || ssidLen > 32 || buf.length < 2 + ssidLen + 1) {
      return ApiStatus.len;
    }
    final passLen = buf[2 + ssidLen];
    if (passLen > 63 || buf.length < 3 + ssidLen + passLen) return ApiStatus.len;
    final String ssid;
    try {
      ssid = utf8.decode(buf.sublist(2, 2 + ssidLen));
    } on FormatException {
      return ApiStatus.refused;
    }
    var pass = '';
    if (passLen > 0) {
      final nonce = s.authNonce;
      final token = s.phone >= 0 ? phones[s.phone] : null;
      if (nonce == null || token == null) return ApiStatus.notAuth;
      final ks = WifiCommands.keystream(token, nonce);
      pass = String.fromCharCodes([
        for (var i = 0; i < passLen; i++) buf[3 + ssidLen + i] ^ ks[i],
      ]);
    }
    wifiSsid = ssid;
    wifiPass = pass;
    _save();
    onWifiChanged(null);
    _wifiConnect();
    return ApiStatus.ok;
  }

  /// Join the saved network: a few seconds of "connecting", then the
  /// result the demo network list decides.
  void _wifiConnect() {
    _wifi.timer?.cancel();
    _wifi
      ..state = 1
      ..rssi = 0;
    notify(Chr.wifi);
    _wifi.timer = Timer(const Duration(seconds: 3), () {
      if (!powered || rebooting || wifiSsid == null) return;
      final net = simNetworks.where((n) => n.ssid == wifiSsid).firstOrNull;
      final pass = wifiPass ?? '';
      if (net == null) {
        _wifi.state = 4;
      } else if (net.auth == 2 ||
          net.rejects ||
          (net.auth == 1 && pass.length < 8)) {
        _wifi.state = 3;
      } else {
        _wifi
          ..state = 2
          ..rssi = net.rssi;
      }
      notify(Chr.wifi);
      if (_wifi.state == 2) {
        onWifiChanged(loopbackIp);
        // The first check comes a little after joining (1–61 min on a real
        // pump; sooner here so the demo shows it).
        _upd.nextCheck = DateTime.now().add(const Duration(seconds: 20));
      } else {
        // Not there or refused: try again a little later, like the pump.
        _wifi.timer = Timer(const Duration(seconds: 30), () {
          if (wifiSsid != null && _wifi.state != 2) _wifiConnect();
        });
      }
    });
  }

  void _resetWifi() {
    _wifi.timer?.cancel();
    _wifi
      ..state = 0
      ..rssi = 0
      ..scanning = false
      ..scan = const [];
  }

  void _pollWifi() {
    if (_wifi.state == 2 && DateTime.now().second % 20 == 0) {
      _wifi.rssi = jitter(simNetworks.firstWhere((n) => n.ssid == wifiSsid).rssi, 2);
    }
  }

  bool get wifiConnected => _wifi.state == 2;
  int get wifiState => _wifi.state;

  // ---- OTA (pump_ota) ----

  bool get otaActive =>
      _ota.active ||
      _ota.state == TankLinkUuids.otaStReady ||
      _ota.state == TankLinkUuids.otaStWriting ||
      _ota.state == TankLinkUuids.otaStVerifyOk ||
      _ota.state == TankLinkUuids.otaStRebooting;

  /// Bytes received of the update being written, and its size.
  (int, int) get otaProgress => (_ota.offset, _ota.size);

  void _resetOta() {
    _ota
      ..state = TankLinkUuids.otaStIdle
      ..err = 0
      ..offset = 0
      ..size = 0
      ..owner = null
      ..active = false
      ..buf = BytesBuilder(copy: false);
  }

  void _otaSetErr(int e) {
    _ota
      ..err = e
      ..state = TankLinkUuids.otaStErr;
    notify(Chr.otaStatus);
  }

  void _otaCleanup({required bool keepErr}) {
    _ota
      ..active = false
      ..offset = 0
      ..size = 0
      ..owner = null
      ..buf = BytesBuilder(copy: false);
    if (!keepErr) {
      _ota
        ..err = 0
        ..state = TankLinkUuids.otaStIdle;
    }
    blocks.remove('ota');
  }

  int _writeOtaCtrl(SimSession s, List<int> buf) {
    final int err;
    switch (buf[0]) {
      case TankLinkUuids.otaOpStart:
        if (buf.length != 1 + 4 + 32) return ApiStatus.len;
        err = _otaStart(s, getU32(buf, 1), buf.sublist(5));
      case TankLinkUuids.otaOpAbort:
        err = _otaAbortFrom(s);
      case TankLinkUuids.otaOpFinish:
        err = _otaFinish(s);
      default:
        return ApiStatus.refused;
    }
    notify(Chr.otaStatus);
    return _refusedIf(err != _OtaErr.ok);
  }

  int _otaStart(SimSession s, int size, List<int> sha) {
    if (_ota.active || _ota.state == TankLinkUuids.otaStRebooting) {
      return _OtaErr.busy;
    }
    if (!s.authed) {
      _otaSetErr(_OtaErr.notAuth);
      return _OtaErr.notAuth;
    }
    if (on) {
      setPump(false, TankLinkUuids.causeSystem);
      _otaSetErr(_OtaErr.pumpOn);
      return _OtaErr.pumpOn;
    }
    if (size < 1024 || size > 0x1C0000 - 0x20) {
      _otaSetErr(_OtaErr.badParam);
      return _OtaErr.badParam;
    }
    _otaCleanup(keepErr: false);
    _ota
      ..sha = Uint8List.fromList(sha)
      ..size = size
      ..offset = 0
      ..active = true
      ..owner = s
      ..lastActivity = DateTime.now()
      ..err = 0
      ..state = TankLinkUuids.otaStReady;
    blocks.add('ota');
    notify(Chr.otaStatus);
    return _OtaErr.ok;
  }

  int _otaWrite(SimSession s, int offset, List<int> data) {
    if (_ota.state == TankLinkUuids.otaStRebooting) return _OtaErr.busy;
    if (!_ota.active) {
      _otaSetErr(_OtaErr.state);
      return _OtaErr.state;
    }
    if (_ota.owner != s) return _OtaErr.busy;
    if (!s.authed) {
      _otaCleanup(keepErr: true);
      _otaSetErr(_OtaErr.notAuth);
      return _OtaErr.notAuth;
    }
    if (offset != _ota.offset ||
        data.isEmpty ||
        _ota.offset + data.length > _ota.size) {
      _otaCleanup(keepErr: true);
      _otaSetErr(_OtaErr.badParam);
      return _OtaErr.badParam;
    }
    _ota.buf.add(data);
    _ota
      ..offset = _ota.offset + data.length
      ..lastActivity = DateTime.now()
      ..state = TankLinkUuids.otaStWriting
      ..err = 0;
    if (_ota.offset & 0xfff == 0 || _ota.offset == _ota.size) {
      notify(Chr.otaStatus);
    } else {
      onChanged();
    }
    return _OtaErr.ok;
  }

  int _otaAbortFrom(SimSession s) {
    if (!_ota.active && _ota.state == TankLinkUuids.otaStIdle) return _OtaErr.ok;
    if (_ota.owner != null && _ota.owner != s) return _OtaErr.notAuth;
    if (_ota.state == TankLinkUuids.otaStRebooting) return _OtaErr.busy;
    _otaCleanup(keepErr: false);
    notify(Chr.otaStatus);
    return _OtaErr.ok;
  }

  int _otaFinish(SimSession s) {
    if (_ota.state == TankLinkUuids.otaStRebooting) return _OtaErr.busy;
    if (!_ota.active) {
      _otaSetErr(_OtaErr.state);
      return _OtaErr.state;
    }
    if (_ota.owner != s) return _OtaErr.busy;
    if (!s.authed) {
      _otaCleanup(keepErr: true);
      _otaSetErr(_OtaErr.notAuth);
      return _OtaErr.notAuth;
    }
    if (_ota.offset != _ota.size) {
      _otaCleanup(keepErr: true);
      _otaSetErr(_OtaErr.badParam);
      return _OtaErr.badParam;
    }
    final image = _ota.buf.takeBytes();
    if (!sameBytes(sha256.convert(image).bytes, _ota.sha)) {
      _otaCleanup(keepErr: true);
      _otaSetErr(_OtaErr.hash);
      return _OtaErr.hash;
    }
    // The real pump also checks the TankLink signature; the demo checks
    // that it is a pump image and takes its version.
    final version = imageVersion(image);
    if (version == null) {
      _otaCleanup(keepErr: true);
      _otaSetErr(_OtaErr.flash);
      return _OtaErr.flash;
    }
    _ota
      ..active = false
      ..state = TankLinkUuids.otaStVerifyOk
      ..err = 0;
    notify(Chr.otaStatus);
    _ota.state = TankLinkUuids.otaStRebooting;
    notify(Chr.otaStatus);
    Timer(const Duration(milliseconds: 1500), () {
      fw = version;
      _upd.offer = null;
      _save();
      restart();
    });
    return _OtaErr.ok;
  }

  void _pollOta() {
    if (!_ota.active) return;
    final idle = DateTime.now().difference(_ota.lastActivity);
    if (idle > const Duration(seconds: 60)) {
      restart();
    } else if (idle > const Duration(seconds: 30)) {
      final owner = _ota.owner;
      if (owner != null && owner != _localSession) _drop(owner);
    }
  }

  // ---- Updates (pump_update) ----

  int get _updateState => switch (_upd.job) {
    _Job.check => 2,
    _Job.install => 3,
    _Job.none => _upd.offer != null ? 1 : 0,
  };

  void _resetUpdate() {
    _upd
      ..job = _Job.none
      ..checkResult = 0
      ..offer = null
      ..lastOk = null
      ..nextCheck = null
      ..retry = const Duration(minutes: 15);
  }

  bool get _checkBusy =>
      on || updateInProgress || pairingOpen || tankPairingOpen;

  bool requestUpdateCheck() {
    if (_wifi.state != 2) {
      _upd.checkResult = 2;
      notify(Chr.wifi);
      return false;
    }
    if (_checkBusy || _upd.job != _Job.none) return false;
    _upd.job = _Job.check;
    notify(Chr.wifi);
    unawaited(_doCheck());
    return true;
  }

  bool requestInstall() {
    if (_upd.offer == null || on || otaActive) return false;
    if (_wifi.state != 2 || _upd.job != _Job.none) return false;
    _upd.job = _Job.install;
    notify(Chr.wifi);
    unawaited(_doInstall());
    return true;
  }

  Future<void> _doCheck() async {
    final boot = bootId;
    int result;
    _Offer? offer;
    var none = false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      if (!internetUp) throw const SocketException('no internet (demo)');
      final req = await client.getUrl(Uri.parse(
        '$_updateServer/v1/firmware/pump/latest?hw=$hwRev&proto=${TankLinkUuids.protoMajor}',
      ));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 404) {
        none = true;
        result = 1;
      } else if (res.statusCode == 200) {
        final j = jsonDecode(body) as Map<String, dynamic>;
        final v = (j['version'] as String).split('.').map(int.parse).toList();
        offer = _Offer(v, j['url'] as String, j['size'] as int, unhex(j['sha256'] as String));
        result = 1;
      } else {
        result = 3;
      }
    } on SocketException {
      result = 2;
    } on TimeoutException {
      result = 2;
    } on HandshakeException {
      result = 2;
    } on FormatException {
      result = 3;
    } finally {
      client.close(force: true);
    }
    if (bootId != boot || !powered) return;
    _upd.checkResult = result;
    if (result == 1) {
      _upd
        ..offer = none || offer == null || !_newer(offer.version) ? null : offer
        ..lastOk = DateTime.now()
        ..retry = const Duration(minutes: 15)
        ..nextCheck = DateTime.now().add(const Duration(hours: 3));
    } else {
      _upd.nextCheck = DateTime.now().add(_upd.retry);
      final next = _upd.retry * 2;
      _upd.retry = next > const Duration(hours: 3) ? const Duration(hours: 3) : next;
    }
    _upd.job = _Job.none;
    notify(Chr.wifi);
  }

  bool _newer(List<int> v) {
    for (var i = 0; i < 3; i++) {
      if (v[i] != fw[i]) return v[i] > fw[i];
    }
    return false;
  }

  /// Download the offer through the update service into the pump's own OTA
  /// session, as pump_update_http.c does.
  Future<void> _doInstall() async {
    final boot = bootId;
    final offer = _upd.offer!;
    final local = _localSession;
    var ok = false;
    for (var attempt = 1; attempt <= 3 && !ok; attempt++) {
      if (attempt > 1) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (on || bootId != boot) break;
      }
      if (_otaStart(local, offer.size, offer.sha) != _OtaErr.ok) break;
      notify(Chr.otaStatus);
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      try {
        if (!internetUp) throw const SocketException('no internet (demo)');
        final req = await client.getUrl(Uri.parse(offer.url));
        final res = await req.close();
        if (res.statusCode != 200) throw const HttpException('status');
        var offset = 0;
        await for (final chunk in res) {
          if (bootId != boot) return;
          for (var at = 0; at < chunk.length; at += 1024) {
            final part = chunk.sublist(at, (at + 1024).clamp(0, chunk.length));
            if (_otaWrite(local, offset, part) != _OtaErr.ok) {
              throw const HttpException('refused');
            }
            offset += part.length;
          }
        }
        ok = offset == offer.size;
      } on IOException {
        ok = false;
      } finally {
        client.close(force: true);
      }
      if (!ok && otaActive) {
        _otaAbortFrom(local);
      }
    }
    if (bootId != boot) return;
    if (ok) {
      _otaFinish(local);
      notify(Chr.otaStatus);
    }
    _upd.job = _Job.none;
    notify(Chr.wifi);
  }

  void _pollUpdate() {
    final next = _upd.nextCheck;
    if (_wifi.state != 2 || next == null || DateTime.now().isBefore(next)) return;
    if (_checkBusy || _upd.job != _Job.none) {
      _upd.nextCheck = DateTime.now().add(const Duration(minutes: 2));
      return;
    }
    _upd.nextCheck = null;
    requestUpdateCheck();
  }
}
