import Foundation

/// Compiled into both the app and the AutoFill extension (docs/ios-app.md).
enum VaultConfig {
    /// The vault over Tailscale. Must carry a real certificate: iOS networking rejects the
    /// mini-PC's self-signed one.
    static let baseURL = URL(string: "https://minipc.jackal-hippocampus.ts.net:449")!

    /// Seconds before a copied username/password leaves the clipboard (matches the web
    /// app's `vault.clipboard_clear_seconds`).
    static let clipboardSeconds: TimeInterval = 30

    /// Keychain access group shared by the app and the extension. Both entitlements list
    /// `$(AppIdentifierPrefix)com.thecorgisquad.corgivault.shared`; the prefix (team ID plus
    /// a dot) reaches the code through each Info.plist's `AppIdentifierPrefix` key.
    static var keychainGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty, !prefix.contains("$(") else {
            // Unsigned build: fall back to the default group (the first one in the
            // entitlement), which is the same shared group anyway.
            return nil
        }
        return prefix + "com.thecorgisquad.corgivault.shared"
    }
}
