import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Little-endian helpers and small crypto for the demo pump, which builds the
/// same bytes as the firmware (docs/PROTOCOL.md).
void putU16(List<int> out, int v) => out
  ..add(v & 0xff)
  ..add((v >> 8) & 0xff);

void putU32(List<int> out, int v) => out
  ..add(v & 0xff)
  ..add((v >> 8) & 0xff)
  ..add((v >> 16) & 0xff)
  ..add((v >> 24) & 0xff);

int getU16(List<int> b, int o) => b[o] | (b[o + 1] << 8);

int getU32(List<int> b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

/// A signed dBm or dB value as the byte the firmware sends.
int i8(int v) => v.clamp(-128, 127) & 0xff;

final _rand = Random.secure();

Uint8List randomBytes(int n) {
  while (true) {
    final b = Uint8List.fromList([for (var i = 0; i < n; i++) _rand.nextInt(256)]);
    if (b.any((v) => v != 0)) return b;
  }
}

int randomU32() {
  while (true) {
    final v = _rand.nextInt(1 << 32);
    if (v != 0) return v;
  }
}

int jitter(int base, int spread) => base + _rand.nextInt(spread * 2 + 1) - spread;

String hexOf(List<int> b) =>
    b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();

Uint8List unhex(String s) => Uint8List.fromList([
  for (var i = 0; i + 1 < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

List<int> hmac(List<int> key, List<int> data) =>
    Hmac(sha256, key).convert(data).bytes;

/// The tank's BLE update token: HMAC-SHA256(link key, "TLota"), 16 bytes.
Uint8List otaToken(List<int> linkKey) =>
    Uint8List.fromList(hmac(linkKey, 'TLota'.codeUnits).sublist(0, 16));

/// The answer to an Auth challenge: HMAC-SHA256(token, "TLauth" || nonce).
Uint8List authAnswer(List<int> token, List<int> nonce) => Uint8List.fromList(
  hmac(token, [...'TLauth'.codeUnits, ...nonce]).sublist(0, 16),
);

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Pump-local seconds since 1970: the local civil time read as if it were
/// UTC, as the firmware stores it.
int localSeconds(DateTime local) =>
    DateTime.utc(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
      local.second,
    ).millisecondsSinceEpoch ~/
    1000;

/// Pump-local days since 1970.
int localDay(DateTime local) => localSeconds(local) ~/ 86400;

/// Monday = 0, as the firmware counts weekdays.
int weekday0(DateTime t) => t.weekday - 1;

/// The version string inside an ESP-IDF app image (esp_app_desc_t, right
/// after the image and first segment headers), or null if it isn't one.
List<int>? imageVersion(List<int> image) {
  const at = 24 + 8; // image header, first segment header
  if (image.length < at + 48) return null;
  // esp_app_desc_t magic word 0xABCD5432.
  if (getU32(image, at) != 0xABCD5432) return null;
  final raw = image.sublist(at + 16, at + 48);
  final end = raw.indexOf(0);
  final text = String.fromCharCodes(end < 0 ? raw : raw.sublist(0, end));
  final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)').firstMatch(text);
  if (m == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!).clamp(0, 255)];
}
