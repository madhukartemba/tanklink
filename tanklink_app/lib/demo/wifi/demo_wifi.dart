import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../link/wifi_link.dart';
import '../sim/pump_sim.dart';

/// A pretend pump's Wi-Fi API (pump_wifi_api.c): a TCP server on the
/// pump's demo address (127.0.0.N, port 7580) with the same frames, tags
/// and sign-in as the real one, so the app's Wi-Fi link runs unchanged.
class DemoWifiServer {
  DemoWifiServer._(this.pump, this.ip, this._server) {
    _server.listen(_accept);
  }

  final PumpSim pump;
  final String ip;
  final ServerSocket _server;
  final _clients = <_Client>{};

  static const maxClients = 3;

  static Future<DemoWifiServer> start(PumpSim pump, String ip) async {
    final server = await ServerSocket.bind(ip, wifiApiPort, shared: true);
    return DemoWifiServer._(pump, ip, server);
  }

  void _accept(Socket socket) {
    if (_clients.length >= maxClients || !pump.wifiConnected) {
      socket.destroy();
      return;
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    late final _Client c;
    c = _Client(this, socket, SimSession(
      wifi: true,
      onNotify: (chr, value) => c.notify(chr, value),
      onDrop: () => c.close(),
    ));
    _clients.add(c);
    pump.openSession(c.session);
    c.hello();
  }

  Future<void> close() async {
    for (final c in [..._clients]) {
      c.close();
    }
    await _server.close();
  }
}

class _Client {
  _Client(this.server, this.socket, this.session) {
    socket.listen(
      _onData,
      onError: (Object _) => close(),
      onDone: close,
      cancelOnError: true,
    );
  }

  final DemoWifiServer server;
  final Socket socket;
  final SimSession session;
  PumpSim get pump => server.pump;

  Uint8List? _key;
  int _txCounter = 0;
  int _rxCounter = 0;
  Uint8List _pending = Uint8List(0);
  bool _closed = false;

  void _send(int type, int chr, List<int> payload, {required bool tagged}) {
    if (_closed) return;
    _txCounter++;
    socket.add(
      buildWifiFrame(type, chr, _txCounter, payload, key: tagged ? _key : null),
    );
  }

  void hello() {
    final (_, info) = pump.read(session, Chr.info);
    _send(WifiFrame.hello, 0, [...session.nonce, ...info], tagged: false);
  }

  void notify(int chr, List<int> value) {
    if (session.authed && _key != null) {
      _send(WifiFrame.notify, chr, value, tagged: true);
    }
  }

  void _onData(List<int> data) {
    _pending = Uint8List.fromList([..._pending, ...data]);
    while (_pending.length >= 2) {
      final n = _pending[0] | (_pending[1] << 8);
      if (n < WifiFrame.headerLen || n > WifiFrame.maxBody) {
        close();
        return;
      }
      if (_pending.length < 2 + n) return;
      final frame = Uint8List.sublistView(_pending, 0, 2 + n);
      _pending = Uint8List.fromList(_pending.sublist(2 + n));
      if (!_handle(frame)) {
        close();
        return;
      }
    }
  }

  /// One whole frame (length included). False = hang up.
  bool _handle(Uint8List f) {
    final type = f[2];
    final chr = f[3];
    final counter = f[4] | (f[5] << 8) | (f[6] << 16) | (f[7] << 24);
    var end = f.length;
    final key = _key;
    if (session.authed && key != null) {
      if (end < 2 + WifiFrame.headerLen + WifiFrame.tagLen) return false;
      end -= WifiFrame.tagLen;
      final want = Hmac(sha256, key).convert(f.sublist(0, end)).bytes;
      var diff = 0;
      for (var i = 0; i < WifiFrame.tagLen; i++) {
        diff |= want[i] ^ f[end + i];
      }
      if (diff != 0 || counter <= _rxCounter) return false;
    }
    _rxCounter = counter;
    final payload = f.sublist(8, end);

    if (!session.authed) {
      // Before sign-in only AUTH and a read of Info.
      if (type == WifiFrame.auth) {
        final status = pump.write(session, Chr.auth, payload);
        final phone = session.phone;
        final token = phone >= 0 ? pump.phones[phone] : null;
        if (status != 0 || token == null || session.authNonce == null) {
          _send(WifiFrame.result, Chr.auth, const [ApiStatus.notAuth], tagged: false);
          return false;
        }
        _key = wifiSessionKey(token, session.authNonce!);
        _send(WifiFrame.result, Chr.auth, const [ApiStatus.ok], tagged: true);
        return true;
      }
      if (type == WifiFrame.read && chr == Chr.info) {
        final (status, value) = pump.read(session, chr);
        _send(WifiFrame.result, chr, [status, ...value], tagged: false);
        return true;
      }
      return false;
    }

    switch (type) {
      case WifiFrame.read:
        final (status, value) = pump.read(session, chr);
        _send(
          WifiFrame.result,
          chr,
          status == 0 ? [status, ...value] : [status],
          tagged: true,
        );
        return true;
      case WifiFrame.write:
        final status = pump.write(session, chr, payload);
        // A signed-out session (unpair) can't tag any more: just close.
        if (!session.authed || _closed) return false;
        _send(WifiFrame.result, chr, [status], tagged: true);
        return true;
      default:
        return false;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    server._clients.remove(this);
    pump.closeSession(session);
    socket.destroy();
  }
}
