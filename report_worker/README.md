# TankLink report service

A Cloudflare Worker at `https://tanklink.madhukartemba.in` with two jobs. Apps 1.4.0 and 1.4.1 use the older name `tanklink-reports.madhukartemba.in`, which points at the same Worker; keep it until nobody runs those versions.

## Release list for update checks (`GET /v1/releases`)

Every app's pump, tank and app update check asks here instead of GitHub. The Worker fetches the `madhukartemba/tanklink` release list (`RELEASES_REPO` in `wrangler.toml`) with `GITHUB_TOKEN` and keeps it for 10 minutes, so GitHub sees about 6 calls an hour however many phones there are. Without it, phones that share an internet connection share GitHub's limit of 60 calls an hour for apps that don't sign in.

- The response is GitHub's JSON as is, with GitHub's ETag; `If-None-Match` gets a 304.
- If GitHub fails, the last copy is served for up to a day.
- If the Worker can't be reached, the app asks GitHub directly (`releasesServiceUrl` in `tanklink_app/lib/update/github_release_util.dart`).
- A fine-grained token can read any public repo, so the reports token works here too.

## Install link (`GET /app`)

Redirects (302) to `TankLink.apk` of the newest `app-v*` release, read from the same cached release list. The install QR code ([`docs/app-qr.svg`](../docs/app-qr.svg)) points here. If the list can't be read, it redirects to the GitHub releases page.

## App Links (`GET /.well-known/assetlinks.json`, `GET /pump`)

`assetlinks.json` lets the TankLink app open `https://tanklink.madhukartemba.in/pump` and `/pump/<serial>` links (the pump's NFC tag) instead of the browser. It names the package and the upload key's certificate SHA-256, so only release builds signed with that key qualify; a debug build still opens the browser. Android fetches it when the app is installed. `/pump` itself redirects to the landing page, which is what a phone without the app sees.

## Latest pump firmware (`GET /v1/firmware/pump/latest?hw=<rev>&proto=<major>`)

For pumps that update themselves over Wi-Fi: the release list is too big for a pump to parse, so this returns just `{"version", "url", "size", "sha256"}` for the newest `pump-v*` release whose manifest has the same `proto_major` and lists `hw` in `hw_revs` (the same rules as the app). Built from the cached release list and cached the same way; `404` if nothing fits, `502` if GitHub can't be reached and nothing is cached. The `url` in the answer points back at this Worker (`GET /v1/firmware/pump/download/<version>.bin`), which streams `pump_node.bin` of that `pump-v*` release from GitHub. The pump then only ever talks to this one host: GitHub's download host (`release-assets.githubusercontent.com`) turned out not to be reachable from every network, and its redirect carries a very long signed address. Only `pump_node.bin` of a release of `RELEASES_REPO` can be fetched this way. The pump verifies the `sha256` and the image's signature itself, so a wrong answer here can't make it run foreign code.

## Problem reports (`POST /v1/report`)

Receives "Report a problem" submissions from the app and files them in a private GitHub repo:

- the full report is saved as `reports/YYYY/MM/<id>.txt`
- one issue per distinct problem; a report with the same fingerprint as an open issue adds a comment instead
- `index/fp-<hash>.json` maps each fingerprint to its issue. GitHub's label filter lags a few seconds behind a new issue, so grouping can't rely on it. Once that issue is closed, the next report opens a new one and the index points there.

If the user fills in **Your email (optional)**, the app sends it as `contact`. The Worker checks it looks like an email, adds a ``Contact: `pat@example.com` `` line to the issue or comment, and labels the issue `has-contact`. Filter by that label to find reports you can follow up on. The email is also in the saved report file. The app remembers it for the next report; clearing the field forgets it.

The app only knows the URL (`ReportSender.endpoint` in `tanklink_app/lib/diag/report_sender.dart`) and the app key. The body format is a shared contract with that file.

## Set up (once)

1. Create a **private** repo, e.g. `tanklink-reports`, with a README so it has a default branch. Set `GITHUB_REPO` in `wrangler.toml` if the name differs.
2. Create a **fine-grained token** (GitHub → Settings → Developer settings → Fine-grained tokens), limited to that repo only, with:
   - Contents: Read and write
   - Issues: Read and write
3. Install Node.js, then in this folder:

   ```bash
   npm install
   npx wrangler login
   npx wrangler secret put GITHUB_TOKEN
   npx wrangler secret put APP_KEY
   ```

   `APP_KEY` is any long random string (`openssl rand -hex 24`). Put the same value in `ReportSender.appKey` in the app.
4. `routes` in `wrangler.toml` puts it on `tanklink.madhukartemba.in` and the older `tanklink-reports.madhukartemba.in` (the domain's DNS is on Cloudflare; deploy creates the records). Keep both: installed apps have them built in.
5. `npx wrangler deploy`. In the app, `ReportSender.endpoint` is `https://tanklink.madhukartemba.in/v1/report` and `releasesServiceUrl` is `https://tanklink.madhukartemba.in/v1/releases`.

## Try it

```bash
npx wrangler dev
```

Put `GITHUB_TOKEN` and `APP_KEY` in a `.dev.vars` file (gitignored) for local runs; point `GITHUB_REPO` at a throwaway repo while testing. Then:

```bash
curl -s localhost:8787/v1/report -H 'content-type: application/json' -d '{"app_key":"<key>","fingerprint":"test-1","title":"Test report","labels":["test"],"summary":"Hello","report_text":"Full report text"}'
```

Check: a new issue the first time, a comment on the same issue the second time, `401` with a wrong key, `413` for a body over 200 KB.

## Limits

- 200 KB per report, 5 reports a minute per IP and 20 a minute in all (`[[ratelimits]]` in `wrangler.toml`).
- The summary is posted inside a code block, so links, images, HTML and @mentions in it don't render.
- The app key can be pulled out of the APK. It only stops casual spam; rotate it with an app release if it gets abused.
- `@` in user text is defused so nobody gets pinged.

## Refresh the release list now (`POST /v1/refresh`)

The release list is cached for 10 minutes, and the pump's "latest firmware" answer follows it. After publishing or deleting a release, `scripts/refresh_worker.sh` makes the Worker forget the list and fetch it again straight away, and prints the newest app, pump and tank release it sees. The endpoint needs the `x-refresh-key` header to match the `REFRESH_KEY` secret (`npx wrangler secret put REFRESH_KEY`); without that secret it does not exist (404), and a wrong key gets 401. The script reads the key from `report_worker/.refresh_key` (gitignored) or `TANKLINK_REFRESH_KEY`. Phones re-check on their own every 14 minutes; the app's "Check for updates" button forces it.

## Landing page (`GET /`)

`public/index.html` is a static page (what TankLink is, plus a Download button that links to `/app`). On Android the button becomes an `intent://` link to `/pump` for the package `com.tanklink.tanklink`: it opens the app when it is installed, and goes to `/app` (the APK) when it isn't. A plain `/pump` link wouldn't do this, because Chrome keeps a tapped link that goes to the same site in the browser. `[assets]` in `wrangler.toml` serves it; paths with no file in `public/` (`/app`, `/pump`, `/.well-known/assetlinks.json`, `/v1/*`, `/health`) still reach `src/index.js`. It goes live with `npx wrangler deploy`.
