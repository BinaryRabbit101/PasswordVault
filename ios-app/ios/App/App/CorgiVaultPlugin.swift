import Capacitor
import UIKit

/// The app's own bridge, so the plugin below can be registered: it lives in the app, not in npm.
class AppViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(CorgiVaultPlugin())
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
    ]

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
