# TankLink

Local rooftop **tank ↔ pump** control — no cloud required.

- **Phone ↔ pump:** BLE (claim/pair, On/Off, settings)
- **Tank ↔ pump:** LoRa (RA-02 / SX1278) — tank TX + pump RX done
- **Hardware:** ESP32-C3 (pump + tank), Flutter app

| Folder | Role |
| --- | --- |
| [`pump_node/`](pump_node/) | ESP32-C3 SuperMini pump (BLE GATT, starter relays, LoRa RX, schedules) |
| [`tank_node/`](tank_node/) | XIAO ESP32-C3 tank sensor (floats, LoRa TX, deep sleep) |
| [`tanklink_app/`](tanklink_app/) | Flutter app — multi-pump, slide-to-start, settings, schedules, in-app updates |
| [`components/tanklink_lora/`](components/tanklink_lora/) | Shared SX1278 driver and LoRa packet format |

**Pin maps (both boards):** [`docs/PINMAPS.md`](docs/PINMAPS.md)  
**BLE + LoRa byte layouts:** [`docs/PROTOCOL.md`](docs/PROTOCOL.md)  
**Build and flash:** [`docs/firmware-build-setup.md`](docs/firmware-build-setup.md)  
**Settings and pins to change:** [`docs/CONFIGURATION.md`](docs/CONFIGURATION.md)  
**Working on this repo with an agent:** [`AGENTS.md`](AGENTS.md)  
**Tank LED error codes:** [`docs/ERROR_CODES.md`](docs/ERROR_CODES.md)

## Quick start

### Firmware (ESP-IDF)

Built with **ESP-IDF v6.1.0** (tag [`v6.1`](https://github.com/espressif/esp-idf/releases/tag/v6.1), commit `fff9895c`). New computer? Follow [`docs/firmware-build-setup.md`](docs/firmware-build-setup.md). To change pins or timings, see [`docs/CONFIGURATION.md`](docs/CONFIGURATION.md).

```bash
. "$HOME/esp/esp-idf/export.sh"
cd pump_node
idf.py set-target esp32c3
idf.py build
idf.py -p /dev/cu.usbmodemXXXX flash monitor
```

Hold the pump **button** ~5 s to enter BLE pairing. Advertise name is `TankLink-XXXX` (MAC suffix).

After adding the pump in the app, set **Starter → two-button**. A new or factory-reset pump defaults to "none" and won't pulse the relays.

`idf.py erase-flash` clears NVS pairing.

See [`pump_node/README.md`](pump_node/README.md) for GATT notes.

### App (Flutter)

Flutter 3.50, JDK 17, Android SDK. See [`docs/firmware-build-setup.md`](docs/firmware-build-setup.md#8-build-the-app).

```bash
cd tanklink_app
flutter pub get
flutter run
```

## Firmware updates (BLE OTA)

Pump firmware can be updated from the app over BLE (dual OTA partitions).

1. Bump `TANKLINK_FW_VERSION` and build `pump_node`
2. Publish a GitHub release tagged `pump-vX.Y.Z` with `pump_node.bin` + `firmware-manifest.json`
3. See [`docs/firmware-release.md`](docs/firmware-release.md) and `./scripts/make_pump_manifest.sh`

First flash after the OTA partition change must be over **USB**. Later updates use the app.

## Status (high level)

- [x] BLE claim / auth / multi-pump
- [x] Pump On/Off + auto-off + buzzer settings
- [x] NeoPixel status + slide-to-start UI
- [x] BLE OTA + GitHub Releases check
- [x] Starter relays (GPIO0/1, active-low) + single button
- [x] Tank node floats + LoRa TX + deep sleep / heartbeat
- [x] Pump LoRa RX + tank auto-pair (app → BLE → LoRa PAIR)
- [x] Daily fill schedules (clock set from the phone)
- [x] Second float: almost-empty sensor or a second tank
- [x] Flow sensor on a tank's inlet: dry-run and wrong-tank stops; with one on every tank the pump follows the water to the tank being filled
- [x] Up to 4 tank sensors per pump (up to 8 tanks), one selected tank filled at a time
- [x] DS3231 RTC: schedules and the tank's last-seen time survive a restart
- [x] Tank solar: 5 V panel on VIN charges the LiPo through the XIAO charger; the app shows the battery trend
- [x] Fill history: the last 200 fills, how long each took and why it stopped
- [x] Fill when low (both floats) and water and power charts

## License

Private / personal use unless otherwise noted.
