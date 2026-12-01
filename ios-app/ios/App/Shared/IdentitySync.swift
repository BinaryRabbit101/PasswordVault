import AuthenticationServices
import Foundation

/// Tells iOS which logins Corgi Vault has (name + username + site, no passwords), so they
/// show in the QuickType bar before the picker is opened. The app runs this on every
/// launch/foreground and when it receives a key; the extension runs it from its
/// configuration screen.
enum IdentitySync {
    /// Returns how many logins were registered. Throws when the vault can't be read.
    @discardableResult
    static func refresh(key: String? = nil) async throws -> Int {
        let identities = try await VaultAPI.identities(key: key)

        var entries: [ASPasswordCredentialIdentity] = []
        for identity in identities where identity.hasPassword {
            let user = identity.username ?? identity.name
            for domain in identity.domains {
                entries.append(ASPasswordCredentialIdentity(
                    serviceIdentifier: ASCredentialServiceIdentifier(identifier: domain, type: .domain),
                    user: user,
                    recordIdentifier: String(identity.id)
                ))
            }
        }

        // iOS only accepts writes once Corgi Vault is turned on in Settings → General →
        // AutoFill & Passwords. Until then the vault is still read, so a bad key shows.
        guard await storeIsEnabled() else { return entries.count }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ASCredentialIdentityStore.shared.replaceCredentialIdentities(with: entries) { _, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        return entries.count
    }

    /// Best-effort refresh for app launch: a missing key or no Tailscale is not an error.
    static func refreshQuietly() {
        guard KeyStore.read() != nil else { return }
        Task { _ = try? await refresh() }
    }

    private static func storeIsEnabled() async -> Bool {
        await withCheckedContinuation { continuation in
            ASCredentialIdentityStore.shared.getState { state in
                continuation.resume(returning: state.isEnabled)
            }
        }
    }
}
