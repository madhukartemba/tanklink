# Tank node (Seeed XIAO ESP32-C3)

Solar-charged tank sensor: FULL + almost-empty floats, button, LED, battery ADC, RA-02 LoRa. A 5 V solar supply on VIN charges the LiPo through the XIAO's charger ([WIRING.md](WIRING.md#power-and-solar)).

See `main/tank_version.h`. Paired: deep sleep heartbeat, **5 min** by default; the app sets it on the pump (Tank sensors → Tank updates) and the tank takes it from the next ACK. Unpaired: button wake, plus a timer wake once a day. Short press (including a tap that is already released) → status + BLE OTA ~10 s. Hold 3 s → LoRa PAIR starts while the button is still held. Holding 3 s during the BLE window also starts pairing.

**Wiring:** [WIRING.md](WIRING.md) · [docs/PINMAPS.md](../docs/PINMAPS.md)

**Must-have:** 10 kΩ **NSS + SCK + MOSI → 3V3**; LED **D5** + DIO0 **D4** (swapped); **MISO on D6** (never D9); battery **120 k/120 k**.

**Always back to sleep, no reset needed.** The tank sits sealed in its enclosure, so only its own button can be pressed. Every wake ends in deep sleep, and every sleep has a timer wake, so no state leaves it asleep (or awake) for good:

- **The button always works, a pairing hold included.** The tank never goes to sleep while the button is down: a press that starts during anything else (an error blink, a send, the boot light) is handled next, and an error blink stops the moment the button goes down. A press that starts in the last moments before sleep wakes the tank when it is released and still counts: a short press as a press, 3 s or more as a pairing hold.
- **Button stuck** (down 20 s without a break): it is not a gesture. The tank sleeps, wakes the moment the button is let go, and arms it again. While it stays down, a float or timer wake doesn't read it as a press, so it can't start pairing by itself.
- **Unpaired, or the saved pairing unreadable:** button wake plus a daily timer wake.
- **Every change reaches the pump.** The inputs wake the tank when they differ from what it last sent the pump, not from what they were when it fell asleep, so a change during a send (a wave at the full mark, water stopping just after it started) is sent straight after it. A change the pump doesn't answer (all five tries) is sent again after 30 seconds and after 2 minutes, then left to the heartbeat; not more often, so a pump that is off can't empty the cell.
- **An input that keeps flapping** (waves on a float, a fluttering flow paddle, a loose wire): after 12 wakes from the two inputs together in 10 minutes, they stop waking the tank until that window has passed. Meanwhile the tank looks at them every 10 seconds and sends only when they differ from what it last sent, so the pump is at most about 10 seconds behind (its flow-sensor checks act after 15–20 s). That costs a wake every 10 seconds, so it is capped at an hour of looking in any 6 hours; past that only the heartbeat reports them until those 6 hours end.
- **Crash, hang or brownout:** the next start sleeps one default heartbeat (5 min, whatever the app sets) with the radio off, then tries again. Each one in a row doubles that sleep (up to 16 heartbeats, 80 minutes), so a fault that repeats can't keep it awake. A normal wake clears it. The count lives in RTC memory, so it survives deep sleep and restarts.
- **A hang:** a wake still running after 10 minutes restarts (the longest real wake, an update, takes about 3), and counts as trouble above.
- **Light:** a soft pulse every time the pump answers (heartbeats too). A heartbeat or float change the pump didn't answer doesn't blink its error code (that kept the tank awake ~8 s); codes show after a button press.

**Sleep:** ~50 µA on BAT± (USB unplugged). BLE only for OTA; no digital-pin `gpio_deep_sleep_hold`.

## Build / flash

Requires **ESP-IDF v6.1.0** (tag `v6.1`). See [`docs/firmware-build-setup.md`](../docs/firmware-build-setup.md).

```bash
. "$HOME/esp/esp-idf/export.sh"
cd tank_node
idf.py build
idf.py -p /dev/cu.usbmodemXXXX flash
```

Hold **BOOT** + tap **RESET** if the port does not enter download mode.
