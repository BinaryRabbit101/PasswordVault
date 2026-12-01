import Capacitor
import UIKit

/// The app's own bridge, so the plugin below can be registered: it lives in the app, not in npm.
class AppViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(CorgiVaultPlugin())
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Cold launch from an otpauth:// link: the web view may have started on the vault list,
        // so open the setup page once we are on screen. (The web app also checks for a pending
        // code itself, see resources/js/app.ts.)
        if CorgiVaultPlugin.pendingCode != nil {
            CorgiVaultPlugin.openSetupPage(in: self)
        }
    }
}

/// Settings → Phone → "Use on this iPhone" (resources/js/lib/nativeApp.ts) hands the device key
/// here. It is checked against the vault, kept in the Keychain group the AutoFill extension
/// shares, and iOS's list of logins is refreshed straight away.
@objc(CorgiVaultPlugin)
class CorgiVaultPlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "CorgiVaultPlugin"
    let jsName = "CorgiVault"
    let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "saveKey", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "status", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "forgetKey", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "hasPendingCode", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "takePendingCode", returnType: CAPPluginReturnPromise),
    ]

    /// The raw otpauth:// link the owner opened (it holds the secret). Memory only: never in a
    /// URL, a log or on disk. The setup page collects it once through `takePendingCode`.
    static var pendingCode: String?

    static let setupPage = URL(string: "https://minipc.jackal-hippocampus.ts.net:449/vault/codes/setup")!

    /// Called for every URL iOS hands the app. Returns true if it was a 2FA setup link.
    @discardableResult
    static func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "otpauth" else { return false }
        pendingCode = url.absoluteString
        return true
    }

    /// Point the web view at the setup page (no secret in the address).
    static func openSetupPage(in controller: UIViewController?) {
        guard let web = (controller as? CAPBridgeViewController)?.bridge?.webView else { return }
        web.load(URLRequest(url: setupPage))
    }

    @objc func hasPendingCode(_ call: CAPPluginCall) {
        call.resolve(["pending": CorgiVaultPlugin.pendingCode != nil])
    }

    @objc func takePendingCode(_ call: CAPPluginCall) {
        let uri = CorgiVaultPlugin.pendingCode
        CorgiVaultPlugin.pendingCode = nil
        if let uri = uri {
            call.resolve(["uri": uri])
        } else {
            call.resolve([:])
        }
    }

    @objc func saveKey(_ call: CAPPluginCall) {
        let key = (call.getString("key") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            call.reject("No key to save")
            return
        }

        Task {
            do {
                // Prove the key works before replacing the one already stored.
                let registered = try await IdentitySync.refresh(key: key)
                guard KeyStore.save(key) else {
                    call.reject("Couldn't save the key in the Keychain")
                    return
                }
                call.resolve(["registered": registered])
            } catch {
                call.reject(error.localizedDescription)
            }
        }
    }

    @objc func status(_ call: CAPPluginCall) {
        call.resolve(["hasKey": KeyStore.read() != nil])
    }

    @objc func forgetKey(_ call: CAPPluginCall) {
        KeyStore.delete()
        call.resolve()
    }
}
