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

## Open (decide during the build)

- Bundle ID (proposal `com.thecorgisquad.corgivault`), icon.
- Whether the extension also registers credential identities with iOS so suggestions
  appear before you open the picker (needs a periodic list of item name + domain + username,
  no passwords, on the phone).
