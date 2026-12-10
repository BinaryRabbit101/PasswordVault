# Corgi Vault — the iPhone app (design, 2026-12-01)

Owner decisions, made top-down on 2026-12-01:

| Rung | Decision |
|---|---|
| What fills logins | iOS **AutoFill Credential Provider** extension (QuickType bar suggestions in Safari + apps, one-time codes, passkeys later). Not a custom keyboard. |
| Where passwords live | **Live lookup** over Tailscale every fill. Nothing stored on the phone except the device key. |
| What the app shows | **The full vault** — the existing site pages in a Capacitor shell. **No Face ID gate** in the app (iOS may still ask Face ID/passcode when a suggestion is picked — that's Apple's, not ours). |
| Who | Owner + Emily, each on their own account (Emily registers as Co-Owner). Emily's Apple ID: owner will send it later. |
| Name | **Corgi Vault** (under the icon and in Settings → General → AutoFill & Passwords). |
| Distribution | TestFlight **internal testers only** — never App Store, no Beta App Review. Builds expire after 90 days → reminder to rebuild. |
| The picker's list | Tapping a row fills it. Each row also has **copy-username and copy-password together on the left** (changed 2026-12-10; the web list's icons and captions). Copying keeps the sheet open and shows a one-line "Password copied" **at the top** of the sheet. The clipboard is local-only (no Handoff) and expires after 30 s, like the web's clipboard clear. Copy-password fetches the password live; the list never carries passwords. A **pencil** at the far right (2026-12-10) edits that login inside the sheet: name and field values, then back to the list. A password field has the generator (wand icon, same rules as the web one), and **Save and fill** saves and puts it straight into the page. Adding or removing fields is done in the app. |
| Set up codes in | Scanning a 2FA setup QR code or tapping an `otpauth://` link opens Corgi Vault. It lists the vault logins for that site (issuer / label domain, same registrable-domain match as AutoFill search); tapping one adds the code to it. No match, or **New item**: a new item opens prefilled (name = issuer, username = account, website if the issuer is a domain, one-time code). Owner saves. Time-based codes only; `otpauth-migration://` (Google Authenticator export, a protobuf blob) is not handled. |

## Shape

- Capacitor iOS shell (same route as Little Pocket Binder: Codemagic cloud builds, no Mac)
  pointing at the vault over Tailscale.
- Native Swift **Credential Provider extension** target. Shares the device key with the
  app through a shared Keychain access group / App Group.
- Extension calls the vault API with the per-device key (`X-Api-Token`, estate standard;
  rename from `X-Device-Token` in the same pass).
- HTTPS via a real Tailscale certificate for `minipc.jackal-hippocampus.ts.net` — the
  app's networking rejects the mini-PC's current self-signed cert.
- Tailscale must be connected on the phone (it can connect on demand).

## Build (first cut, 2026-12-01)

| Piece | Where |
|---|---|
| Capacitor shell | `ios-app/` (not `app/`: that's Laravel's). `server.url` = `https://minipc.jackal-hippocampus.ts.net:449/vault`; `www/offline.html` shows when the host can't be reached ("Is Tailscale connected?"). No web build. |
| Bundle IDs | app `com.thecorgisquad.corgivault`, extension `com.thecorgisquad.corgivault.autofill`. Never change once a build reaches TestFlight. iPhone only, portrait, iOS 17+. |
| Native plugin | `ios-app/ios/App/App/CorgiVaultPlugin.swift` (`CorgiVault.saveKey / status / forgetKey`), registered by `AppViewController`. |
| Shared code (both targets) | `ios-app/ios/App/Shared/`: `VaultConfig` (host, 30 s clipboard), `KeyStore` (Keychain), `VaultAPI`, `IdentitySync`. |
| Extension | `ios-app/ios/App/AutoFill/`: `CredentialProviderViewController` + `CredentialListViewController` + `EditLoginViewController`. |
| Cloud build | `codemagic.yaml` → `ios-testflight`, started by hand. |
| Server API | `routes/api.php` → `api.autofill.*`, `App\Http\Controllers\Api\AutofillController`, auth by `App\Http\Middleware\AuthenticateApiToken`. |

### How the device key reaches the extension

1. Sign in to the vault inside Corgi Vault (password + 2FA; passkeys don't work inside an
   app's web view).
2. **Settings → Phone**: generate the device key if there isn't one, then tap
   **Use on this iPhone** (only shown inside the app — `resources/js/lib/nativeApp.ts`
   detects the Capacitor bridge).
3. The page calls the native plugin through the bridge (`nativePromise('CorgiVault',
   'saveKey', {key})`). The app first proves the key against `/api/autofill/identities`,
   then stores it in the Keychain group `<TeamID>.com.thecorgisquad.corgivault.shared`, which
   both the app and the extension list in `keychain-access-groups`. No App Group needed.
4. It registers the logins with iOS straight away, and again every time the app comes to the
   front, so new items appear in the QuickType bar.
5. Turn on **Settings → General → AutoFill & Passwords → Corgi Vault**. Its configuration
   screen refreshes the list once more and says how many logins it registered.

The app uses the same device key as the Vault Lookup Shortcut: rolling it in Settings → Phone
means tapping **Use on this iPhone** again.

### How "Set up codes in" works

1. `Info.plist` registers the `otpauth` URL scheme. `SceneDelegate` hands every incoming URL to `CorgiVaultPlugin.handle(url:)` (warm: `scene(_:openURLContexts:)`; cold: `connectionOptions.urlContexts` in `willConnectTo`). The raw link is kept in a static in memory only.
2. Warm: the web view is pointed at `/vault/codes/setup` straight away. Cold: `AppViewController.viewDidAppear` does it; the site's `app.ts` also asks the plugin (`hasPendingCode`) on load and whenever the page becomes visible, and navigates there if a code is waiting, so the cold path doesn't depend on Capacitor's load order.
3. **The secret is never in a URL** (nginx logs them). `/vault/codes/setup` calls `takePendingCode` over the bridge (returns `{uri}` once, then clears it), parses it in the browser (`resources/js/lib/otpauth.ts`), and asks `GET /vault/codes/matches?domain[]=…&name=…` for logins to offer (no secrets in that response). The code is saved in a request body: tapping a login fetches the item's fields, sets/adds its one-time-code field and sends the ordinary `PUT /items/{id}`; **New item** opens the ordinary new-item sheet prefilled (`ItemSheet`'s `prefill` prop), which `POST /items`.
4. The existing one-time-code field holds the **base32 secret** only (the server reduces an `otpauth://` link to its `secret`), so that is what is stored. The field generates SHA-1 / 6 digits / 30 s; a setup link asking for anything else shows a warning. An item that already has a one-time-code field gets it replaced after a confirm; the old secret stays in the field's history.
5. Opened outside the app, or with nothing pending, the page just says to open a 2FA setup QR code or link on the iPhone and pick Corgi Vault.

### Server API (`X-Api-Token: <device key>`; `X-Device-Token` / Bearer still accepted)

| Call | Returns |
|---|---|
| `GET /api/autofill/identities` | `{identities: [{id, name, username, urls[], domains[], has_password, has_totp}]}` — never a password or TOTP secret |
| `GET /api/autofill/search?url[]=…&domain[]=…` | `{matches: [...same shape]}`, items sharing a registrable domain with any given site |
| `GET /api/autofill/items/{id}` | `{id, name, username, password, totp, totp_expires_in}` |
| `GET /api/autofill/items/{id}/edit` | `{id, name, fields: [{id, label, type, value}]}` — every field, secrets included, for the picker's edit screen |
| `PUT /api/autofill/items/{id}` | Body `{name?, fields?: [{id, value}]}`. Changes only what is sent (old values go to the field's history); returns the login's identity. So a device key can now change logins, not just read them. |

All are throttled (60/min), scoped to the vaults the key's owner belongs to, sent
`Cache-Control: no-store`, and only reachable from `ALLOWED_CIDRS` (Tailscale) like the rest
of the site. The fill key does not unlock them.

### One-time codes

The extension answers iOS 18's one-time-code requests (`prepareOneTimeCodeCredentialList`,
`ASOneTimeCodeCredential`) from the item's TOTP field, behind the Swift condition
`CORGI_OTP` on the AutoFill target. It is written blind (no Mac here): if that part ever
fails to compile on Codemagic, remove `CORGI_OTP` from the AutoFill target's
`SWIFT_ACTIVE_COMPILATION_CONDITIONS` in `project.pbxproj` and `ProvidesOneTimeCodes` from
`AutoFill/Info.plist`, and passwords keep working. One-time-code identities are not
registered with iOS yet (only passwords are), so codes come from the picker, not the
QuickType bar. Passkeys: later.

### What the mini-PC needs

- A real Tailscale certificate for `minipc.jackal-hippocampus.ts.net` served on :449, with
  that name in nginx `server_name`.
- `.env`: `ALLOWED_CIDRS` must include `100.64.0.0/10` (Tailscale). No other key has to
  change: `SESSION_DOMAIN=null` gives a host-only cookie that works on any hostname, there is
  no Sanctum/stateful-domain list, and request URLs follow the request's host. Leave
  `APP_URL` alone unless passkeys should move to the Tailscale name: Fortify derives the
  passkey relying-party ID from it, so changing it orphans passkeys made under the old one.

## Open (decide during the build)

- ~~Bundle ID~~ `com.thecorgisquad.corgivault` (first cut). Icon: placeholder (the PWA's lock
  at 1024 px) until the owner picks one.
- ~~Register credential identities?~~ Yes in the first cut: name + username + domain, no
  passwords, refreshed on every app foreground. Owner can veto.
