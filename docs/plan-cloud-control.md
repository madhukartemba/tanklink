# Plan: cloud control of the pump (Cloudflare)

Status: **Plan only. Nothing is built.** Phase 0 (hardware spike) decides whether the rest goes ahead. Android app only. Everything runs on Cloudflare's **free** plan.

## Goal

1. Control a pump from anywhere, with the same screens as at home: the app uses local Wi-Fi or Bluetooth when it can, and the cloud only when neither reaches the pump.
2. A login, so the cloud knows which pumps are yours.
3. **Only genuine TankLink pumps can connect to the cloud.** Each pump gets its own key and a certificate signed by a TankLink device CA that never leaves this Mac. Anything without one is turned away.
4. The cloud stays an extra path. If it is down, out of free quota, or turned off, Bluetooth and local Wi-Fi work exactly as now.

## Targets

In order of priority. Each one is a pass/fail check for the test matrix.

**1. Never make the pump less safe**

- A cloud failure never changes what the pump is doing. If the link drops mid-fill, the fill carries on under the normal rules (float, auto-off, schedules).
- **No stale commands.** A start or stop that reaches the pump more than **10 s** after the phone sent it is dropped, not run late. Nothing is queued while the pump is offline.
- The cloud code never blocks the control loop, the button, Bluetooth or LoRa.
- The lowest free heap stays **≥ 30 KB**, with no restarts caused by the cloud, in a 24-hour soak.

**2. Secure**

- No command runs without a paired phone's token. The login alone, or the cloud alone, is not enough.
- Every connection is checked against the device CA. A pump without a certificate never gets through.
- Revoking a pump cuts it off within **1 minute** (its room closes the socket straight away).
- No secrets in logs on the pump, the Worker or the app.

**3. Reliable**

- Online **≥ 99 %** of the time the pump's Wi-Fi is up.
- Back online within about **1 minute** after a router restart or power cut (at most 5 minutes with backoff).
- A dead link is noticed within about **3 minutes** (3 missed pings at 60 s). The app then shows "Offline since …" with the last known state and its age, never stale data that looks live.

**4. Feels instant**

- Opening the app away from home shows live state within **3 s** on mobile data, including the token refresh and the pump sign-in.
- A stop or start reaches the relay within **1.5 s**; a state change reaches the phone within **2 s**.
- Moving between home Wi-Fi, Bluetooth and the cloud needs no reconnect screen. Only the "Away" bar shows it.

**5. Light and free**

- Each pump uses **< 1 MB** of data a day (mostly the keep-alive) and **< 10 %** of any free daily Cloudflare limit, which leaves room for about 10 pumps at no cost.
- The cloud code adds at most about **40 KB** to the firmware image.

The 10 s command age needs the phone and the pump to agree on time. The phone's frames through the cloud carry its send time (unix ms) in the slot header, and the pump compares it with its SNTP time; a pump without SNTP time refuses start from away (stop is always run).

## Decisions

| Question | Decision | Why |
| --- | --- | --- |
| Where | The existing report Worker (`tanklink.madhukartemba.in`) plus one **Durable Object per pump** | Already deployed and on our domain; Durable Objects hold WebSockets and are on the free plan (SQLite-backed only) |
| Pump ↔ cloud | One outgoing **WebSocket over TLS** the pump keeps open | The pump never listens on the internet; works behind any home router, no port forwarding |
| What the cloud carries | The **existing Wi-Fi transport frames**, unchanged, tunnelled | Sign-in and every command stay end to end between the phone and the pump (the phone's pairing token). A stolen login or a compromised Worker still can't send a command |
| Device identity | Per-pump **ECDSA P-256 key** in a flash partition, **compact certificate** signed by an offline TankLink CA, challenge-response at connect | Works on the free plan. Cloudflare's "bring your own CA" mTLS is Enterprise only |
| eFuses, flash encryption, secure boot | **Not used** | Nothing irreversible on the boards. The cost is spelled out under "Threat model" |
| Login | **Sign in with Google**, checked by the Worker itself, then our own short-lived session tokens. Accounts limited to an **allowlist** | Free, no email sending, no password storage. The allowlist keeps it "my cloud" |
| Which pumps an account sees | **Binding**: a phone already paired with the pump, nearby, asks the pump to sign a binding for its account | Proves both the login and real access to the pump; no codes to type |
| Accounts and bindings storage | **D1** (SQLite) | Free: 5 GB, 5M reads and 100k writes a day, far above our use |

## Out of scope

- iOS, web dashboard.
- Pump firmware updates **through** the cloud (the pump downloads its own already; Bluetooth and local Wi-Fi stay for phone-sent updates).
- Setting the pump's Wi-Fi, pairing tanks or phones, factory reset, or forgetting phones from away. These need someone at the pump.
- Internet alerts. They are Phase 5 of [`plan-alerts.md`](plan-alerts.md). Once this plan is built, that phase gets simpler: the alert goes up the open WebSocket instead of a separate HTTPS call. Do it right after this plan.
- Sharing a pump with other people's accounts (more than one allowlisted account can bind the same pump, which covers a household).

## How it fits together

```
 Phone app ──WSS──► Worker ──► Durable Object "pump:<device_id>" ◄──WSS── Pump
 (Google login,      (login,      (holds the pump socket and up to       (device cert,
  session token)      binding,     2 phone sockets, passes frames,         signed challenge)
                      device       keeps last state, online/offline)
                      check)
                         │
                         └── D1: accounts, sessions, bindings, revoked devices
```

1. The pump on Wi-Fi with the cloud switch on opens `wss://tanklink.madhukartemba.in/v1/cloud/pump`.
2. The Worker sends a random challenge. The pump answers with its certificate and a signature over the challenge. The Worker checks the certificate against the CA public key, the signature against the certificate's key, and that the device isn't revoked, then hands the socket to that pump's Durable Object.
3. The phone signs in with Google, gets a session token from the Worker, and opens `wss://.../v1/cloud/phone?pump=<device_id>`. The Worker checks the token and that the account has a binding for that pump, then hands the socket to the same Durable Object.
4. The Durable Object forwards frames both ways. Inside them the phone runs the normal HELLO / AUTH handshake with the pump's own nonce, exactly as over TCP. The cloud never has the phone's token or the session key.

## Threat model

| Attacker | What stops them |
| --- | --- |
| Someone on the internet sends commands to a pump | They need a Google account on the allowlist, a binding for that pump, **and** a paired phone's token for the end-to-end sign-in |
| A fake or cloned board (copied firmware, another ESP32) connects as a TankLink pump | No CA-signed certificate for a key it holds: the challenge fails. Firmware images contain no keys |
| Someone connects claiming another pump's `device_id` | The certificate binds `device_id` to a public key; they can't sign with that key |
| Replay of a captured pump handshake | Fresh challenge per connect, signature covers it; TLS hides it anyway |
| Someone with **physical access and a USB cable** dumps a genuine pump's flash | **Not stopped** (no flash encryption, by decision). They get that one pump's key. Fix: revoke that `device_id` (`scripts/revoke_pump.sh`); other pumps are unaffected. The firmware signing key is not on the board, so they still can't push firmware to anyone |
| Stolen phone or leaked session token | Access tokens last 15 minutes; refresh tokens are revoked from the account screen or by removing the email from the allowlist. They still need the pump token, which lives in the phone's secure storage (same exposure as today at home) |
| Cloudflare (or a leaked Worker secret) | Sees pump state in plaintext (inside TLS, as with local Wi-Fi: not secret). **Can't** forge commands or replies: frames are tagged with the end-to-end session key. Can drop or delay traffic |
| Lost CA private key | No new pumps can be provisioned. Make a new CA, put both public keys in the Worker, re-provision over USB at leisure |
| Leaked CA private key | Anyone can mint pump certificates. Make a new CA, re-provision every pump over USB, drop the old CA public key from the Worker |

## Device identity (the "OEM" part)

This is called **device attestation** or a **device certificate / manufacturer CA**. Matter and AWS IoT do the same thing with X.509; we use a compact certificate the Worker can check with WebCrypto in a few lines, without an X.509 parser.

### The CA

- `keys/device_ca_key.pem`: ECDSA P-256, made once with `openssl ecparam -name prime256v1 -genkey`. **Gitignored, backed up offline like `keys/firmware_signing_key.pem`.** Only `scripts/provision_pump.sh` uses it.
- Its public key goes in `report_worker/wrangler.toml` `[vars]` as `DEVICE_CA_PUBKEYS` (a list, so a new CA can be added before the old one goes). It is public; no secret needed.

### On the pump: the `ident` partition

The partition table has a free gap from `0x12000` to `0x20000`. Add:

```
ident,    data, 0x40,    0x12000, 0x2000,
```

- Sector 1 (`0x12000`): the private key. Sector 2 (`0x13000`): the certificate. Separate sectors so writing the certificate never touches the key.
- **Not NVS**, so a factory reset (`nvs_flash_erase`) keeps the identity. Only `idf.py erase-flash` wipes it, and then the pump needs provisioning again.
- Partition-table change: the first flash must be over USB with `erase-flash`, which clears pairing (as `AGENTS.md` says). Say so in the release notes.

Each sector: `magic "TLID"(4) ver(1) len(2) body crc32(4)`, so a blank or half-written sector reads as "none".

### Certificate (compact, 140 bytes)

| Bytes | Field |
| --- | --- |
| 1 | format version (1) |
| 6 | `device_id` (the pump's MAC, as in Info) |
| 1 | `PUMP_HW_REV` |
| 4 | issued, unix seconds |
| 1 | CA index (which `DEVICE_CA_PUBKEYS` entry signed it) |
| 65 | device public key, uncompressed P-256 |
| 64 | CA signature, ECDSA P-256 / SHA-256, raw `r‖s`, over every byte before it with the label `"TLdevcert"` prepended |

No expiry: a pump in a pump house must not stop working on a date. Revocation is by `device_id` in D1.

### Provisioning (once per pump, over USB)

The key is made **on the pump** and never leaves it.

1. Flash the firmware with `erase-flash` as usual.
2. At boot, `pump_ident.c` finds no key, makes one (`mbedtls_ecp_gen_key`, from the hardware RNG with Wi-Fi or BLE up) and saves it to sector 1. While it has no certificate it logs one line every 10 s: `IDENT: need cert id=<12 hex> hw=<n> pub=<130 hex>`.
3. `scripts/provision_pump.sh [port]` reads that line from the serial port, refuses if the id isn't the MAC that `esptool read-mac` reports, signs the certificate with the CA key, writes it to `0x13000` with `esptool write-flash`, and resets the pump. It appends `device_id, issued, pubkey` to `keys/provisioned.csv` (gitignored, backed up with the CA).
4. The pump logs `IDENT: ok id=<...>`. Cloud features stay hidden in the app until a pump has a valid identity (Cloud characteristic, below).

### Connect handshake

Pump ↔ Worker, as WebSocket text frames (JSON, short, once per connect):

1. Worker → pump: `{"t":"chal","n":"<32 random bytes, base64>","v":1}`
2. Pump → Worker: `{"t":"auth","cert":"<base64>","sig":"<base64>","fw":"0.40.0","proto":[maj,min]}` where `sig` = ECDSA over `"TLcloud" ‖ host ‖ n ‖ device_id`.
3. Worker checks: CA signature, `sig` with the certificate's key, `device_id` not revoked, `hw` known. On success: `{"t":"ok"}` and the socket moves to the Durable Object. On failure: close code 4001 with no detail, and the pump backs off 1 hour.

Signing is software P-256 on the C3 (no ECC hardware); expect a few hundred ms once per connect. Measure it in Phase 0.

## Login

- **Android**: Credential Manager "Sign in with Google" (`google_sign_in` / `credential_manager` package), which returns a Google **ID token** for our OAuth client id.
- **Worker** `POST /v1/auth/google` with the ID token: checks the signature against Google's JWKS (cached per its `Cache-Control`), `iss`, `aud` = our client id, `exp`, `email_verified`, and that the email is in `ALLOWED_EMAILS` (a secret, comma-separated). Then:
  - creates or finds the account (`sub` is the key, not the email),
  - returns an **access token** (JWT, HS256 with secret `SESSION_KEY`, 15 minutes, `sub`, `sid`) and a **refresh token** (32 random bytes; only its SHA-256 is stored in D1, 30 days, rotated on every use; reuse of an old one revokes the whole session family).
- `POST /v1/auth/refresh`, `POST /v1/auth/logout`, `GET /v1/me` (account, bound pumps, sessions), `DELETE /v1/me/sessions/<sid>`.
- The app keeps both tokens in `flutter_secure_storage`, next to the pump tokens.
- Rate limits with the existing `[[ratelimits]]` bindings: login per IP, refresh per account, phone sockets per account.

## Binding a pump to an account

The app does this when the user turns on "Control from away" for a pump it is connected to **locally** (Bluetooth or local Wi-Fi), signed in to both the pump and the cloud.

1. App → Worker `POST /v1/bind/start` → `{"bind_nonce": 16 bytes, "account": <account id hash, 16 bytes>}`.
2. App → pump (local, signed-in session) Cloud characteristic op `BIND_SIGN(account_hash, bind_nonce)`. The pump answers with its certificate and an ECDSA signature over `"TLbind" ‖ account_hash ‖ bind_nonce ‖ owner_epoch`.
3. App → Worker `POST /v1/bind/finish` with that. The Worker checks it as in the handshake, and that the nonce is its own and under 5 minutes old, then stores `(account, device_id, owner_epoch)`.

**`owner_epoch`**: 8 random bytes in NVS (`tl_cloud/epoch`), made on first use. A factory reset erases it, so the pump comes back with a new one; on its next connect the Worker sees the change and **deletes every binding** for that pump. Selling or resetting a pump cuts every old account off without anyone touching the cloud.

Unbind: from the app (`DELETE /v1/bind/<device_id>`), from the pump (Cloud op `UNBIND_ALL`, which rolls `owner_epoch`), or by factory reset.

## The Durable Object (`PumpRoom`)

- `idFromName(device_id hex)`. SQLite-backed (the only kind on the free plan): `new_sqlite_classes = ["PumpRoom"]` migration in `wrangler.toml`.
- **WebSocket Hibernation API is required**: `ctx.acceptWebSocket(ws, ["pump"|"phone:<slot>"])`, handlers `webSocketMessage` / `webSocketClose`. An idle object is not billed for duration; without hibernation one always-connected pump uses most of the free daily compute.
- **Keep-alive without waking it**: `ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("p", "q"))`. The pump sends `"p"` every 60 s (a text frame); the runtime answers `"q"` without running our code. The pump treats 3 missed answers as a dead link.
- One pump socket (a new one replaces the old), at most **2 phone sockets** (the pump's memory budget, below).
- **Framing over the socket**: binary messages carrying exactly one Wi-Fi transport frame (`docs/PROTOCOL.md#wi-fi-transport`). Phone → object: `sent_ms(8, unix ms)` then the frame. Object → pump: `slot(1) sent_ms(8)` then the frame. Pump → object: `slot(1)` then the frame; object → phone: the bare frame. `slot` 1–2 names the phone. `sent_ms` is for the 10 s command age (Targets); it is outside the tag, so it guards against network delay, not against the cloud itself. Control messages from the object to the pump (`{"t":"open","slot":1}`, `{"t":"close","slot":1}`) are JSON text frames.
- Keeps the last **State** notification and the time it arrived (from the pump's NOTIFY frames, which are signed but not encrypted), so the app can show "Last seen 14:02, tank 1 full" when the pump is offline. Online/offline from socket open/close.
- **Refuses through the cloud** (drops the frame and answers with a RESULT status 3, so the user sees a clear message): writes to Wifi, Pair, OtaCtrl/OtaData, and the Cmd opcodes for factory reset, forget-other-phones, tank pairing and unpair. The **pump enforces the same list** for cloud sessions; the object's check is only for a friendly error.

## Pump firmware

### New files

| File | Job |
| --- | --- |
| `pump_ident.c/.h` | Reads the `ident` partition, makes the key on first boot, logs the provisioning line, `pump_ident_sign(label, parts…)`, `pump_ident_cert()`, `pump_ident_ok()` |
| `pump_cloud.c/.h` | The WebSocket client (`espressif/esp_websocket_client` in `idf_component.yml`), handshake, keep-alive, reconnect, and the two cloud "clients" fed into the same frame handling as TCP |

### Changes

- `pump_wifi_api.c`: split frame handling from the socket so `pump_cloud.c` can feed it. Cloud sessions get ids from a new range (`PUMP_API_CLOUD_ID_BASE`, two slots) and a `remote` flag on `pump_api_session_t`.
- `pump_api.c`: when `s->remote`, refuse the list above with `PUMP_API_ERR_REFUSED`. Starting the pump from away is allowed only if the pump's **"Allow start from away"** setting is on (off by default); stop is always allowed. All normal start checks still apply.
- New characteristic **Cloud**, UUID suffix `0x16`, authed, read + write + notify. Read: `enabled(1) state(1: off, no identity, connecting, connected, rejected, revoked) allow_remote_start(1) bound_count(1, as last told by the Worker) last_error(1) device_id(6)`. Write ops: `SET_ENABLED on`, `SET_REMOTE_START on`, `BIND_SIGN account_hash(16) nonce(16)` (reply readable once: `cert(140) sig(64)`), `UNBIND_ALL`. Bump `TANKLINK_PROTO_MINOR`. Not writable from a cloud session.
- `pump_config.c`: `cloud_on` (default off), `remote_start` (default off) in the settings blob; `tl_cloud/epoch` in NVS.
- `partitions_ota.csv`: the `ident` line.
- `pump_update.c`: before the pump's own HTTPS download, close the cloud socket; reconnect after. Two TLS sessions at once don't fit (Memory).
- `docs/CONFIGURATION.md`, `docs/PROTOCOL.md` ("Cloud" characteristic, cloud framing, refused operations), `docs/PINMAPS.md` unchanged.

### Connection behaviour

- Connect only with Wi-Fi up, time set (TLS needs it), `cloud_on`, a valid identity, and **free heap above 45 KB** (otherwise wait and log `CLOUD: low heap`).
- Reconnect backoff: 5 s, doubling to 5 minutes, ±20 % jitter. After a 4001 rejection: 1 hour. After 4003 (revoked): stop until the next boot or the switch is toggled.
- TLS: the same certificate bundle as updates (`esp_crt_bundle_attach`), server name checked. No certificate pinning (Cloudflare rotates its certificates).
- Log one line per state change (`CLOUD: connected`, `CLOUD: rejected`), never the challenge, signature or frames.

### Memory (the real risk)

About 80 KB is free with BLE and Wi-Fi up; the pump's own HTTPS download dips to about 39 KB. A held TLS session with `CONFIG_MBEDTLS_DYNAMIC_BUFFER` costs roughly 15–25 KB idle and more during the handshake. Cloudflare doesn't do the TLS max-fragment-length extension, so the 16 KB receive buffer stays. Budget:

- the cloud socket is closed during the pump's own update download;
- at most 2 cloud phone slots; each reuses the TCP client buffers (0.5 KB, growing to 2 KB only for OTA, which is refused over the cloud anyway);
- websocket client task stack 4 KB, buffer 1 KB;
- **pass condition** (Phase 0): BLE + 2 local Wi-Fi phones + cloud connected + 2 cloud phones, the `DIAG: heap` lowest stays **≥ 30 KB** over 24 hours. If not, drop to 1 cloud phone; if still not, stop here.

## Worker

- `report_worker/src/index.js` routes `/v1/auth/*`, `/v1/me*`, `/v1/bind/*`, `/v1/cloud/pump`, `/v1/cloud/phone`; new modules `src/auth.js` (Google check, tokens), `src/devcert.js` (certificate and signature checks, shared by handshake and binding), `src/pump_room.js` (the Durable Object).
- `wrangler.toml`: Durable Object binding and migration, D1 binding (`DB`), `DEVICE_CA_PUBKEYS`, `GOOGLE_CLIENT_ID` vars; secrets `SESSION_KEY`, `ALLOWED_EMAILS`.
- D1 tables: `accounts(sub, email, created)`, `sessions(sid, sub, refresh_hash, family, expires, revoked)`, `bindings(sub, device_id, owner_epoch, created)`, `devices(device_id, first_seen, last_seen, fw, revoked)`, `bind_nonces(nonce, sub, expires)`. Migrations in `report_worker/migrations/`.
- `scripts/revoke_pump.sh <device_id>`: marks it revoked (via `wrangler d1 execute`) and tells its Durable Object to close the socket with 4003.
- Free-plan limits to keep in mind: 100k Worker requests and 100k Durable Object requests a day, 10 ms CPU per Worker request. Our use is a few thousand a day. When a daily limit runs out, cloud requests fail until 00:00 UTC; local control is unaffected.

## App

- `lib/cloud/cloud_auth.dart`: Google sign-in, tokens, refresh, logout. `lib/cloud/cloud_link.dart`: a third link beside `wifi_link.dart` and `ble_link.dart`, speaking the same frames over the WebSocket (so `PumpChr` and every screen work unchanged).
- `pump_session.dart` link order: **local Wi-Fi → Bluetooth → cloud**. Switch back to a local link as soon as one appears.
- While on the cloud: a thin "Away · over the internet" bar; the refused actions are greyed with "Only at home"; the start slider is hidden unless the pump allows start from away, and asks for a second confirmation.
- Pump offline in the cloud: show the last state from the Durable Object with its age, no controls.
- Settings → **Account** (sign in/out, sessions, bound pumps). Pump settings → **Control from away** (switch, "Allow start from away", bind / unbind, state from the Cloud characteristic). Hidden when the pump has no identity.
- Tests: cloud framing (slot byte), certificate parse, Cloud characteristic payloads in `test/protocol_test.dart`.

## Phases

| Phase | Work | Done when |
| --- | --- | --- |
| 0 | **Spike**: a test Worker + Durable Object that echoes; a throwaway pump build that connects to it over WSS with BLE and local Wi-Fi up, signs a P-256 challenge in software | Heap pass condition above met over 24 h; sign time measured; hibernation confirmed in the Cloudflare dashboard (duration ≈ 0 while idle); free-plan request counting checked (does each WebSocket message count?) |
| 1 | Pump identity: `ident` partition, `pump_ident.c`, `scripts/provision_pump.sh`, CA made and backed up | A provisioned pump logs `IDENT: ok`; factory reset keeps it; erase-flash loses it |
| 2 | Worker: device handshake, `PumpRoom`, D1, revoke script | A provisioned pump connects; an unprovisioned one, a wrong signature and a revoked id are refused; `scripts/cloud_check.py` (a reference phone client, like `wifi_api_check.py`) signs in end to end through the room |
| 3 | Pump: cloud client, Cloud characteristic, refused list, remote-start setting, update interplay | Builds; on a board: connects, reconnects after Wi-Fi loss and Worker redeploy, closes during its own update |
| 4 | Worker: login, binding, `owner_epoch` | Allowlisted Google account binds a pump; factory reset drops the binding; an email off the list is refused |
| 5 | App: account, cloud link, away UI | `flutter analyze` clean, tests pass; on a phone with Wi-Fi off and out of Bluetooth range, State updates and stop works |
| 6 | Docs (`PROTOCOL.md`, `CONFIGURATION.md`, `firmware-build-setup.md` provisioning, `report_worker/README.md`, `AGENTS.md` shared contracts), release notes | Released with `scripts/release.sh`; notes say: USB `erase-flash` once, then provisioning, then pair again |

Suggested commits follow the phases, for example `Pump identity: per-device key and certificate.`

## Shared contracts this adds

| Contract | Pump | Worker | App |
| --- | --- | --- | --- |
| Device certificate layout, signature labels (`TLdevcert`, `TLcloud`, `TLbind`) | `pump_ident.c` | `src/devcert.js` | certificate parse only (`cloud_link.dart`) |
| Cloud framing (slot byte, control messages, close codes) | `pump_cloud.c` | `src/pump_room.js` | `cloud_link.dart` |
| Cloud characteristic | `gatt_payloads.c`, `pump_api.c`, `tanklink_uuid.h` | — | `protocol.dart`, `tanklink_uuids.dart` |
| Operations refused over the cloud | `pump_api.c` | `src/pump_room.js` | greyed actions in the UI |

## Test matrix (real hardware)

| Case | Expect |
| --- | --- |
| Phone on mobile data, pump on home Wi-Fi | Home screen live within 3 s; stop works; start only with "Allow start from away" and its confirmation |
| Walk home | App moves to local Wi-Fi or Bluetooth without a reconnect screen |
| Router off for 10 min | App shows last state with its age; pump reconnects within 5 min of the router coming back |
| Worker redeployed | Pump and phones reconnect by themselves |
| Unprovisioned board / board with a copied `ident` from another pump but its own MAC | Refused (4001) / connects only as the copied pump; revoking that id cuts it off |
| Factory reset | Old bindings gone; the app's account no longer lists the pump |
| Through the cloud: Wi-Fi setup, firmware update, factory reset | Refused with "Only at home" |
| Pump downloads its own update while cloud is on | Cloud closes, update succeeds, cloud reconnects; heap lowest above 30 KB |
| 24 h soak with cloud and 2 local phones | No reboot; `DIAG: heap` lowest stable |
| Daily free limit hit (simulate with a tiny rate limit) | Cloud errors in the app; Bluetooth and local Wi-Fi unaffected |

## Things to check early (could change the plan)

1. Heap with a held TLS socket (Phase 0). The whole plan depends on it.
2. Whether WebSocket messages count toward the free 100k/day Durable Object requests, and how auto-responses are counted. At one ping a minute it fits either way for a few pumps; at more pumps, lengthen the ping.
3. Software P-256 sign time on the C3 with BLE and Wi-Fi busy (watchdog, BLE timing). If it is too slow, sign on a short-lived task.
4. `esp_websocket_client` code size: the OTA image is about 1.5 MB of the 1.75 MB slot.
5. Credential Manager Google sign-in on the sideloaded release APK: the OAuth client is tied to the upload key's SHA-256 (`d4000075…ecc3a1`), not the debug key.
