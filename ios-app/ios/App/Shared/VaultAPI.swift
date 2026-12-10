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

/// Everything the edit screen shows: the name and every field, secrets included.
struct VaultEditableLogin: Decodable {
    struct Field: Decodable {
        let id: Int
        let label: String
        let type: String
        let value: String?
    }

    let id: Int
    let name: String
    let fields: [Field]
}

enum VaultError: LocalizedError {
    case noKey
    case badKey
    case notFound
    case refused(String)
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
        case .refused(let reason):
            return reason
        case .server(let status):
            return "The vault answered with an error (\(status))."
        case .unreachable(let detail):
            return "Can't reach the vault. Is Tailscale connected? (\(detail))"
        }
    }
}

/// The AutoFill calls (routes/api.php → api.autofill.*), authenticated with the
/// device key as `X-Api-Token`.
enum VaultAPI {
    private struct ErrorBody: Decodable { let message: String? }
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

    static func editable(id: Int) async throws -> VaultEditableLogin {
        try await get("api/autofill/items/\(id)/edit")
    }

    /// Saves only what changed: the name (if given) and new values by field id.
    static func save(id: Int, name: String?, values: [Int: String]) async throws {
        var body: [String: Any] = [:]
        if let name = name { body["name"] = name }
        if !values.isEmpty {
            body["fields"] = values.map { ["id": $0.key, "value": $0.value] as [String: Any] }
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        let _: VaultIdentity = try await send("api/autofill/items/\(id)", method: "PUT", body: data)
    }

    private static func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], key: String? = nil) async throws -> T {
        try await send(path, query: query, key: key)
    }

    private static func send<T: Decodable>(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: Data? = nil,
        key: String? = nil
    ) async throws -> T {
        guard let key = key ?? KeyStore.read() else { throw VaultError.noKey }

        var components = URLComponents(url: VaultConfig.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }

        var request = URLRequest(url: components.url!)
        request.setValue(key, forHTTPHeaderField: "X-Api-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpMethod = method
        if let body = body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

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
        case 422:
            let reason = (try? decoder.decode(ErrorBody.self, from: data))?.message
            throw VaultError.refused(reason ?? "The vault didn't accept that.")
        default:
            throw VaultError.server(status)
        }
    }
}
