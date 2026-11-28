import Foundation
import Security

public struct ServerConfig: Codable, Hashable, Sendable {
    public var baseURL: URL
    public var token: String

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }
}

extension ServerConfig {
    public static func bundled(in bundle: Bundle = .main) -> ServerConfig? {
        guard
            let urlString = bundle.object(forInfoDictionaryKey: "SkylineServerURL") as? String,
            let token = bundle.object(forInfoDictionaryKey: "SkylineServerToken") as? String,
            !token.isEmpty,
            let url = URL(string: urlString), url.host() != nil
        else { return nil }
        return ServerConfig(baseURL: url, token: token)
    }
}

public struct KeychainVault: Sendable {
    public enum Item: String, Sendable {
        case server
        case deviceID
    }

    private let accessGroup: String

    public init(accessGroup: String = AppGroup.identifier) {
        self.accessGroup = accessGroup
    }

    public func seedBundledServer(preferences: Preferences = Preferences()) {
        guard !preferences.seededBundledServer, let bundled = ServerConfig.bundled() else { return }
        if serverConfig == nil, !saveServerConfig(bundled) { return }
        preferences.seededBundledServer = true
    }

    public var serverConfig: ServerConfig? {
        read(.server).flatMap { try? JSONDecoder().decode(ServerConfig.self, from: $0) }
    }

    public func saveServerConfig(_ config: ServerConfig?) -> Bool {
        guard let config else {
            delete(.server)
            return true
        }
        guard let data = try? JSONEncoder().encode(config) else { return false }
        return write(data, for: .server)
    }

    public func deviceID() -> String {
        if let data = read(.deviceID), let id = String(data: data, encoding: .utf8) {
            return id
        }
        let id = UUID().uuidString.lowercased()
        _ = write(Data(id.utf8), for: .deviceID)
        return id
    }

    private func read(_ item: Item) -> Data? {
        var query = query(for: item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func write(_ data: Data, for item: Item) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = SecItemUpdate(query(for: item) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(for: item).merging(attributes) { $1 } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    private func delete(_ item: Item) {
        SecItemDelete(query(for: item) as CFDictionary)
    }

    private func query(for item: Item) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(accessGroup).skyline",
            kSecAttrAccount as String: item.rawValue,
            kSecAttrAccessGroup as String: accessGroup,
        ]
    }
}
