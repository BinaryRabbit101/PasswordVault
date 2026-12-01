import Foundation

/// A login as the vault lists it: never carries a password.
struct VaultIdentity: Decodable {
    let id: Int
    let name: String
    let username: String?
    let urls: [String]
    let domains: [String]
    let hasPassword: Bool
    let hasTotp: Bool
}

/// One login fetched live, the only response that carries a password.
struct VaultCredential: Decodable {
    let id: Int
    let name: String
    let username: String?
    let password: String?
    let totp: String?
}

enum VaultError: LocalizedError {
    case noKey
    case badKey
    case notFound
    case server(Int)
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "No device key on this iPhone yet. Open Corgi Vault, go to Settings → Phone and tap Use on this iPhone."
        case .badKey:
            return "The vault didn't accept this iPhone's key. Open Corgi Vault, go to Settings → Phone and tap Use on this iPhone again."
        case .notFound:
            return "That login isn't in the vault any more."
        case .server(let status):
            return "The vault answered with an error (\(status))."
        case .unreachable(let detail):
            return "Can't reach the vault. Is Tailscale connected? (\(detail))"
        }
    }
}

/// The three AutoFill calls (routes/api.php → api.autofill.*), authenticated with the
/// device key as `X-Api-Token`.
enum VaultAPI {
    private struct IdentityList: Decodable { let identities: [VaultIdentity] }
    private struct MatchList: Decodable { let matches: [VaultIdentity] }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    static func identities(key: String? = nil) async throws -> [VaultIdentity] {
        let list: IdentityList = try await get("api/autofill/identities", key: key)
        return list.identities
    }

    /// Logins matching the sites iOS is asking about (domains or full URLs).
    static func search(_ services: [String]) async throws -> [VaultIdentity] {
        guard !services.isEmpty else { return [] }
        let query = services.map { URLQueryItem(name: "url[]", value: $0) }
        let list: MatchList = try await get("api/autofill/search", query: query)
        return list.matches
    }

    static func credential(id: Int) async throws -> VaultCredential {
        try await get("api/autofill/items/\(id)")
    }

    private static func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], key: String? = nil) async throws -> T {
        guard let key = key ?? KeyStore.read() else { throw VaultError.noKey }

        var components = URLComponents(url: VaultConfig.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }

        var request = URLRequest(url: components.url!)
        request.setValue(key, forHTTPHeaderField: "X-Api-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw VaultError.unreachable(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            return try decoder.decode(T.self, from: data)
        case 401:
            throw VaultError.badKey
        case 404:
            throw VaultError.notFound
        default:
            throw VaultError.server(status)
        }
    }
}
