import AuthenticationServices
import UIKit

/// Corgi Vault's AutoFill extension (docs/ios-app.md). Every password is fetched live from the
/// vault over Tailscale; nothing but the device key is stored on the phone.
class CredentialProviderViewController: ASCredentialProviderViewController {

    // MARK: - The picker (key icon in the QuickType bar, or "Passwords…")

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        showList(mode: .password, services: serviceIdentifiers)
    }

    #if CORGI_OTP
    /// iOS 18: a one-time-code field asks for codes. Remove CORGI_OTP from the AutoFill target's
    /// Swift conditions if this ever stops compiling (docs/ios-app.md).
    @available(iOS 18.0, *)
    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        showList(mode: .oneTimeCode, services: serviceIdentifiers)
    }
    #endif

    // MARK: - A QuickType suggestion was tapped

    /// No UI: fetch the password and fill. Any problem falls back to the UI below, which says
    /// what went wrong.
    override func provideCredentialWithoutUserInteraction(for credentialRequest: ASCredentialRequest) {
        guard credentialRequest.type == .password,
              let id = Int(credentialRequest.credentialIdentity.recordIdentifier ?? "") else {
            cancel(.credentialIdentityNotFound)
            return
        }
        guard KeyStore.read() != nil else {
            cancel(.userInteractionRequired)
            return
        }

        Task {
            do {
                let credential = try await VaultAPI.credential(id: id)
                completePassword(credential)
            } catch {
                cancel(.userInteractionRequired)
            }
        }
    }

    override func prepareInterfaceToProvideCredential(for credentialRequest: ASCredentialRequest) {
        guard let id = Int(credentialRequest.credentialIdentity.recordIdentifier ?? "") else {
            cancel(.credentialIdentityNotFound)
            return
        }

        let screen = MessageViewController(message: "Fetching from the vault…", busy: true, buttonTitle: "Cancel") { [weak self] in
            self?.cancel(.userCanceled)
        }
        embed(screen)

        Task {
            do {
                let credential = try await VaultAPI.credential(id: id)
                completePassword(credential)
            } catch {
                screen.show(message: error.localizedDescription, busy: false, buttonTitle: "Close")
            }
        }
    }

    // MARK: - Settings → AutoFill & Passwords → Corgi Vault turned on

    override func prepareInterfaceForExtensionConfiguration() {
        let screen = MessageViewController(message: "Getting your logins from the vault…", busy: true, buttonTitle: "Done") { [weak self] in
            self?.extensionContext.completeExtensionConfigurationRequest()
        }
        embed(screen)

        Task {
            do {
                let count = try await IdentitySync.refresh()
                screen.show(message: "Corgi Vault is ready. \(count) logins will be suggested as you sign in.", busy: false, buttonTitle: "Done")
            } catch {
                screen.show(message: error.localizedDescription, busy: false, buttonTitle: "Done")
            }
        }
    }

    // MARK: - Helpers

    private func showList(mode: CredentialListViewController.Mode, services: [ASCredentialServiceIdentifier]) {
        let list = CredentialListViewController(mode: mode, services: services.map { $0.identifier })
        list.onCancel = { [weak self] in self?.cancel(.userCanceled) }
        list.onPick = { [weak self] credential in
            guard let self = self else { return }
            switch mode {
            case .password:
                self.completePassword(credential)
            case .oneTimeCode:
                self.completeOneTimeCode(credential)
            }
        }
        embed(UINavigationController(rootViewController: list))
    }

    private func completePassword(_ credential: VaultCredential) {
        let password = ASPasswordCredential(user: credential.username ?? "", password: credential.password ?? "")
        extensionContext.completeRequest(withSelectedCredential: password, completionHandler: nil)
    }

    private func completeOneTimeCode(_ credential: VaultCredential) {
        #if CORGI_OTP
        if #available(iOS 18.0, *), let code = credential.totp {
            extensionContext.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: code), completionHandler: nil)
            return
        }
        #endif
        cancel(.failed)
    }

    private func cancel(_ code: ASExtensionError.Code) {
        extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: code.rawValue))
    }

    private func embed(_ child: UIViewController) {
        children.forEach { old in
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }
}

/// A one-message screen with an optional spinner and one button.
final class MessageViewController: UIViewController {
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let button = UIButton(type: .system)
    private let action: () -> Void

    init(message: String, busy: Bool, buttonTitle: String, action: @escaping () -> Void) {
        self.action = action
        super.init(nibName: nil, bundle: nil)
        label.text = message
        button.setTitle(buttonTitle, for: .normal)
        if busy { spinner.startAnimating() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.addAction(UIAction { [weak self] _ in self?.action() }, for: .primaryActionTriggered)
        spinner.hidesWhenStopped = true

        let stack = UIStackView(arrangedSubviews: [spinner, label, button])
        stack.axis = .vertical
        stack.spacing = 20
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    func show(message: String, busy: Bool, buttonTitle: String) {
        label.text = message
        button.setTitle(buttonTitle, for: .normal)
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
    }
}
