# Security / trust review — Waypoint launcher (fork `rymdlego/waypoint-launcher`, branch `eu-wow-account`)

Reviewed at commit `200fdcd` (upstream `wowlocal/main` + one fork commit: EU endpoint in `WoWAccountDiscovery.swift`).
Scope: the shipped targets in `Package.swift` (`Sources/Waypoint`, `Sources/WaypointCore`, `Sources/waypoint-cli`) and `scripts/bundle.sh`.
Method: grep across all sources for network, keychain, process, file-write and crypto APIs, then reading the hits. Not every file was read line by line.
Intended use: a local, ad-hoc-signed build for native macOS WoW, EU region.

## Verdict

**No exfiltration, telemetry or hidden network traffic found.** Every network destination the app can reach is a Blizzard host, except three:
- the author's Sparkle appcast on `storage.yandexcloud.net`
- the author's Wine runtime on `storage.yandexcloud.net`
- one pinned GitHub release asset (D3DMetal)

With a local `scripts/bundle.sh` build, `SIGN_IDENTITY` unset and no `build/windows-runtime-release`, none of those three can be reached. Credentials stay in the login Keychain and the WebKit cookie store. They are sent only to Blizzard, and logs actively redact them. Diagnostics are saved to a local file and never uploaded.

Things to know (none of them malicious):
- **Build-flag trap (fixed in the fork):** upstream `bundle.sh` turned the author's Yandex feed on automatically whenever `SIGN_IDENTITY` was a real identity, so self-updates would install the author's builds. The fork's `bundle.sh` now sets a feed and Sparkle key only from explicit `SPARKLE_FEED` / `SPARKLE_PUBLIC_KEY`; by default the app has neither.
- Waypoint writes to Battle.net's own state: `net.battle` preferences, the shared `/Users/Shared/Battle.net/Agent/product.db` and each game's `.product.db` (details in §5). This is how it is designed to work, but it does change Battle.net's files.
- One private API is used: `responsibility_spawnattrs_setdisclaim`, looked up with `dlsym` (`Spawn.swift:22`). It is benign; terminals use the same call so that macOS privacy prompts are attributed to the game.

---

## 1. Network destinations (verified by reading)

| Destination | Where | When |
|---|---|---|
| `https://{eu,us,kr}.version.battle.net/v2/products/<p>/{versions,cdns}` | `TACT/CDN.swift:85` | Checking for game builds, installing, updating |
| Blizzard CDN mirrors from the `cdns` table (HTTPS only; plain-HTTP entries are dropped) | `TACT/CDN.swift:64-72`, requests at `:289` | Downloading game data |
| `https://eu.battle.net/login/en/?externalChallenge=login&app=WoW` | `GameLauncher.swift:176-186`, loaded in WKWebView at `WebLogin.swift:190,338,469` and `CredentialLogin.swift:37` | Sign-in |
| `https://account.battle.net/oauth2/authorization/account-settings`, plus in-page `fetch('/api/')` and `/api/details` (same origin) | `ProfileFetcher.swift:25,30-37,60` | Reads the BattleTag and email of the signed-in session |
| `eu.actual.battle.net:1119` and `us.actual.battle.net:1119`, TLS with normal certificate checks | `WoWAccountDiscovery.swift:65-68,428` | Listing WoW1/WoW2 game accounts. The EU entry was added by the fork |
| `http://localhost:0/?ST=…` | `BrowserLoginReturn.swift:9`, `GameLauncher.swift:190`, `WebLogin.swift:16-45` | **Never contacted.** Port 0 cannot be reached. The redirect is caught in the navigation delegate and cancelled |
| User's default browser opened at the Blizzard login URL | `BrowserReturnSheet.swift:134` | Only if you choose "Sign In with Browser" |
| `storage.yandexcloud.net/macos-releases/waypoint/appcast.xml` and `/tip/appcast.xml` | `ReleaseChannel.swift:10-11`, used at `AppUpdater.swift:162,289-291` | **Only if Info.plist has `SUFeedURL`.** See below |
| `storage.yandexcloud.net/macos-releases/waypoint/windows/<sha>.zip` | `WindowsRuntimeDownload.swift:14-18` | **Only if** `Resources/WindowsRuntime/distribution.json` was bundled, and only when a Windows game is played |
| `github.com/Sikarugir-App/Wrapper/releases/download/v1.0/Template-1.0.15.tar.xz` (pinned SHA-256) | `WindowsGraphics.swift:40-42,89` | Windows D3DMetal titles only. Bundled only together with the Windows runtime |

- No other URL literals exist in the sources. `wowdev.wiki` and `github.com/AsherJN` appear only in comments.
- There is no `NWListener`, socket, bind or listen anywhere. No analytics, crash-reporting or telemetry SDKs.
- The only third-party dependency is Sparkle 2.9.5, pinned to revision `79bc9e8` (`Package.resolved`). SwiftPM fetches it from GitHub at build time.

**Sparkle in a local build (verified):**
- `bundle.sh:37-41`: with `SIGN_IDENTITY` unset (ad-hoc `-`) and `SPARKLE_FEED` unset, `feed` is empty. Lines 81-87 then leave out `SUFeedURL` and the automatic-check keys.
- `AppUpdater.swift:60-63`: without `SUFeedURL`, `init` returns before `SPUStandardUpdaterController` is created (line 65). `controller` stays nil, so `checkNow` and `setReceivesTips` do nothing (`:110`, `:215`).
- `feedURLString(for:)` (`:289`) does return the Yandex feed unconditionally. It is a delegate method, though, and Sparkle only calls it once a controller exists. No controller is ever created, so it never runs.
- `ReleaseReturn` (the tip→release downgrade, which fetches the stable feed at `AppUpdater.swift:162`) is only called from `AppUpdater.init` after the controller exists, or from `setReceivesTips` after `guard controller != nil`. It also needs a Developer ID team (`ReleaseReturn.runningTeam`), which an ad-hoc build doesn't have.
- The one other caller is `AppDelegate.swift:18`, the `--waypoint-swap-release` argv swap mode. It makes no network calls and only runs when Waypoint itself spawns it.
- `bundle.sh:54` embeds the author's Sparkle public key (`SUPublicEDKey`) in every build. That has no effect without a feed. Remove it, or replace it with your own if you ever set up a feed.

## 2. Credentials, tokens, cookies

- **Saved password** (optional, "Save Login in Keychain…"): stored as a JSON `{username,password}` in a generic-password item, service `Waypoint Battle.net passwords`. Accessibility is `WhenUnlockedThisDeviceOnly` and it is not synchronizable (`SavedLogin.swift:18-60`). Background reads never show a Keychain prompt (`:29`). `description` is redacted (`:15`).
- **Login tickets (ST tokens):** stored per account in a Keychain item, service `Waypoint Battle.net login tokens`, as a JSON map from codename to token (`Accounts.swift:120-188`). This item has no explicit accessibility or synchronizable attribute, so the defaults apply (login keychain, not iCloud-synced).
- **Handing the token to the game:** written to `net.battle` preferences under `Launch Options/WoW/WEB_TOKEN`. It is encrypted with AES-128-CBC using Battle.net's own fixed scheme: a hard-coded "entropy" XORed with your user name, salt `someSalt`, zero IV (`LaunchOptions.swift:33,98-100,146-191`). This copies what Battle.net does so the game can read it, so it is obfuscation rather than real protection; any process running as you can decrypt it, the same as with Battle.net itself.
- **Cookies:** each account has its own persistent `WKWebsiteDataStore(forIdentifier:)`, or the shared default store (`WebLogin.swift:97-102`). They live in WebKit's store under `~/Library/WebKit/<bundle id>`. They are deleted on sign-out (`:110-128`).
- **UserDefaults (`dev.waypoint.launcher`):** account list (id, BattleTag, email, tint) at `Accounts.swift:106-116`; WoW game-account choices (`WoWAccountStore.swift:198-215`); auto-login retry state (`SavedLogin.swift:108`). No secrets are stored here.
- **Where credentials go:** the password and username go only into the Blizzard login form via `callAsyncJavaScript` arguments (§3). The token goes only to `net.battle` preferences and the TLS connection to `*.actual.battle.net:1119`. Nowhere else.
- **Logs** (`Diagnostics.swift`): JSONL files in `~/Library/Logs/Waypoint/`, rotated (5 MB × 10), and mirrored to the unified log under subsystem `dev.waypoint.launcher`.
  - Sanitizing covers every field (`:191-262`). Secret-named keys are redacted. URL queries, fragments and userinfo are stripped, which removes `ST=`. Anything that looks like a token (`XX-<32hex>-<n>`) is redacted, as are Authorization/Cookie/Bearer values and NSError `userInfo`.
  - Auth log calls record only source, codename and region (for example `AppModel.swift:1895,2285,2443`). The profile log records whether a BattleTag or email exists, not their values.
  - The launch log records the executable and its arguments (`-launcherlogin -uid wow`). The token is not on the command line.
- **Diagnostics export** (`DiagnosticsReport.swift`, `AppDelegate.swift:205-218`): an `NSSavePanel` writes one local JSONL file containing a system and games snapshot (install paths, versions, region) plus the last week of logs. It is **not uploaded anywhere**; there is no upload code at all. `waypoint-cli diagnose` just prints the same data.

## 3. Web login (verified by reading)

- `TokenCatcher` (`WebLogin.swift:8-58`) watches navigations for the `localhost:0?ST=` redirect, cancels it and parses the token. No local HTTP server exists.
- Injected JavaScript:
  - `launcherBackdrop` (`WebLogin.swift:80-95`): only sets a dark background colour.
  - `hidePasskeyScript` (`:241-255`): hides "Use passkey" buttons.
  - `accountNameScript` (`:260-275`): **reads the `#accountName` (email/phone) field value only** and posts it to the native handler `waypointAccountName`. That handler (`:279-282`) only uses it to name the account locally, stored via `AppModel.swift:2391`. The script does **not** read the password field.
  - `LoginForm.script` (`LoginForm.swift:17-58`): *fills* the username and password from named arguments. It never reads them back, and it returns only a status string. Before filling, it checks both natively (`LoginForm.isTrusted`, `:6-13`) and inside JS that the page is `https`, the expected host (`eu.battle.net`), port 443, path `/login…`, and that the form posts to the same origin. Each step is submitted at most once per attempt.
  - `ProfileFetcher.script` (`ProfileFetcher.swift:29-46`): same-origin `fetch` calls on `account.battle.net` that return accountId, BattleTag and email to the app.
- `BrowserLoginReturn.parse` (`BrowserLoginReturn.swift:5-21`): you paste the localhost URL from your browser. It is strictly validated: `http://localhost:0/`, exactly one `ST`, the token regex, and the expected account owner. The pasteboard is cleared afterwards (`BrowserReturnSheet.swift:110-119`), and the pasteboard is never read on its own.
- The user agent pretends to be Safari (`WebLogin.swift:70`).

## 4. Executing code and spawning processes

What is reachable when playing native macOS WoW only (verified):
- The game is started with `NSWorkspace.openApplication` on the installed WoW `.app`, arguments `-launcherlogin -uid <uid>` (`GameLauncher.swift:97-106,131-138`). The `Spawn.detached` path (posix_spawn plus the private disclaim call, `Spawn.swift:21-56`) is used for non-WoW games and for the self-swap.
- Game files come from Blizzard's CDN and are verified by TACT/CASC content hash. They are installed, not executed, until you press Play.
- Other child processes (all `ChildCommand` at `/usr/bin/*`, fixed arguments):
  - `hdiutil` and `ditto` in `ReleaseReturn`: unreachable in a local build (§1).
  - `ditto -x -k`, `tar` and `codesign` in the Windows runtime/graphics preparation: unreachable without a bundled runtime.
  - `/usr/bin/open` in the swap mode.
- `SystemGameIcon.swift:13,60` creates icon-only app bundles in `~/Library/Caches/<bundle id>/GameIcons.noindex`. Their "executable" is a symlink to `/usr/bin/false`, and they are never launched.
- No shell, `osascript`, `NSAppleScript`, `system()` or `popen` is used anywhere.

**Wine/Windows path (not reachable for you):**
- `WindowsRuntime.resources` (`WindowsRuntime.swift:25-32`) is nil unless `SharedSupport/Windows` or `Resources/WindowsRuntime/distribution.json` was bundled. `bundle.sh:126-140` bundles them only if `build/windows-runtime-release/distribution` exists, or if `WINDOWS_RUNTIME` is set. Neither is true in this checkout (`build/` is absent).
- If it were enabled: the download is checked against a SHA-256 pinned in the signed descriptor *before* extraction (`WindowsRuntimeDownload.swift:58-60`), then Wine is executed.
- A user default `windowsRuntimeOverride` lets a local path be used as the runtime (`WindowsRuntime.swift:233-238`).
- **Not checked in depth:** `WindowsRuntime.swift`, `WindowsBridge.swift`, `WindowsLaunchOptions.swift`, `WineProcesses.swift`, `HearthstoneLogin.swift`.

## 5. Writes outside the game folder and Waypoint's own prefs

- **`net.battle` preferences** (`~/Library/Preferences/net.battle.plist`): `Launch Options/WoW/{WEB_TOKEN,REGION,LOCALE,GAME_ACCOUNT}` (`LaunchOptions.swift:96-108`). Waypoint also keeps its own notes domain, `dev.waypoint.launch-options` (`:15,136-140`).
- **`/Users/Shared/Battle.net/Agent/product.db`**: Waypoint adds or updates install records for games it installed. It does this only if the file already exists, only while Battle.net isn't running, and aborts if the file changed meanwhile (`BattleNetInstallMetadata.swift:35-114`). It is called from `AppModel.swift:484` and `waypoint-cli repair-install-metadata`.
- **In the game folder:** `.product.db`, `.build.info`, `Data/` and `WTF/Config.wtf` (language lines only, `Languages.swift:120-133`).
- **Waypoint's own locations:**
  - `~/Library/Application Support/Waypoint/` (catalog, download state, Windows prefixes)
  - `~/Library/Caches/…` (CDN cache, icon bundles)
  - `~/Library/Logs/Waypoint/`
  - Keychain items (§2)
  - WebKit data stores
- An uninstall deletes the game folder. It has a protected-path list (`GameUninstaller.swift:491-493`). **Not reviewed in depth.**

## 6. Obfuscation, blobs, hard-coded keys, unrelated code

- No base64 payloads, encoded strings or dynamic code loading. The only `dlsym` is the disclaim call noted above.
- Hard-coded values found, all explained:
  - `TokenCipher.entropy` and `someSalt` (`LaunchOptions.swift:147-148`): Battle.net's public RegistryDarwin scheme, needed so WoW can read the token.
  - Sparkle EdDSA public key (`bundle.sh:54`).
  - Jenkins lookup3 and CASC checksum constants (`TACT/Lookup3.swift`, `CASCStorage.swift:29-32`).
  - SHA-256 pins for Wine, DXMT and D3DMetal (`WindowsRuntime.swift:81-82`, `WindowsGraphics.swift:42`).
- Code beyond your use case, which is upstream's broader feature set rather than anything hidden:
  - Hearthstone/Diablo IV shared sign-in (`SharedSignIn.swift`, `HearthstoneLogin.swift`)
  - Overwatch settings
  - the whole Windows/Wine stack
  - the tip channel and the self-swap
- The repo also contains `tools/`, `site/` and Python release scripts. They are not compiled into the app, and were **not reviewed**.

## Not checked

- Sparkle's own source (it is pinned, and inert without a controller).
- The TACT/CASC parsers, for memory safety: `CASCStorage`, `BLTE`, `Formats`.
- The Windows files listed in §4, `GameUninstaller` in detail, `AppModel.swift` beyond the auth and launch paths, and the UI files.
- The `scripts/*.py` files and `release.sh`.
- No build or runtime test was done. For example, the absence of `SUFeedURL` was confirmed by reading `bundle.sh`, not by inspecting a built `Info.plist`. After building, check with `plutil -p build/Waypoint.app/Contents/Info.plist | grep SU`.

## What to re-check when merging upstream

Review any diff to these files closely:
- **Network and hosts:** `ReleaseChannel.swift`, `AppUpdater.swift`, `ReleaseReturn.swift`, `scripts/bundle.sh` (feed defaults, `WINDOWS_RUNTIME` default, public key), `Package.swift` and `Package.resolved` (new dependencies or Sparkle bumps), `TACT/CDN.swift`, `WoWAccountDiscovery.swift`, `SharedSignIn.swift`, `WindowsRuntimeDownload.swift`, `WindowsGraphics.swift`.
- **Login and credentials:** `WebLogin.swift` (injected scripts, message handlers), `CredentialLogin.swift`, `LoginForm.swift`, `ProfileFetcher.swift`, `BrowserLoginReturn.swift`, `BrowserReturnSheet.swift`, `SavedLogin.swift`, `Accounts.swift`, `LaunchOptions.swift`, `GameLauncher.swift`.
- **Logging and export:** `Diagnostics.swift` (the redaction lists), `DiagnosticsReport.swift`. Watch for any new upload or "send report" code.
- **Execution:** `Spawn.swift`, `ChildCommand.swift`, `AppDelegate.swift` (argv modes), `WindowsRuntime.swift`.
- **Battle.net state:** `BattleNetInstallMetadata.swift`, `ProductDB.swift`, `GameUninstaller.swift`.
- **Quick greps after each merge:**
  - `rg -n 'https?://' Sources`
  - `rg -n 'URLSession|NWConnection|NWListener|WKUserScript|evaluateJavaScript|callAsyncJavaScript|addScriptMessageHandler|dlsym|Process\(\)|posix_spawn|base64' Sources`
  - Any new host must be Blizzard, localhost:0 or a pinned GitHub asset.
