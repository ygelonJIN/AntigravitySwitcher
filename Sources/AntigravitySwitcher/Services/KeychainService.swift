import Foundation
import Security

/// 管理 AntiGravity 在 macOS 钥匙串中的凭证项（service: "gemini", account: "antigravity"）
enum KeychainService {
    private static let serviceName = "gemini"
    private static let accountName = "antigravity"

    enum ExportResult {
        case found(Data)
        case notFound
        case accessDenied(OSStatus)
    }

    static func exportCredentialResult() -> ExportResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return data.isEmpty ? .notFound : .found(data)
        }
        if status == errSecItemNotFound {
            return .notFound
        }
        return .accessDenied(status)
    }

    static func exportCredentialData() -> Data? {
        if case .found(let data) = exportCredentialResult() {
            return data
        }
        return nil
    }

    static func restoreCredentialData(_ data: Data) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            if let sharedAccess = makeSharedAccess() {
                addQuery[kSecAttrAccess as String] = sharedAccess
            }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
            }
            return
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
    }

    /// 构造同时信任 AntiGravity 客户端与本切换器的钥匙串访问控制，避免切换后双方互相弹窗授权
    private static func makeSharedAccess() -> SecAccess? {
        var trustedApps: [SecTrustedApplication] = []

        var selfApp: SecTrustedApplication?
        if SecTrustedApplicationCreateFromPath(nil, &selfApp) == errSecSuccess, let selfApp {
            trustedApps.append(selfApp)
        }

        let agyAppPath = "/Applications/Antigravity.app"
        if FileManager.default.fileExists(atPath: agyAppPath) {
            var agyApp: SecTrustedApplication?
            if SecTrustedApplicationCreateFromPath(agyAppPath, &agyApp) == errSecSuccess, let agyApp {
                trustedApps.append(agyApp)
            }
        }

        guard !trustedApps.isEmpty else { return nil }
        var access: SecAccess?
        let status = SecAccessCreate("Antigravity Credential" as CFString, trustedApps as CFArray, &access)
        return status == errSecSuccess ? access : nil
    }

    static func clearCredential() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName
        ]
        // 优先置空值以保留原有钥匙串访问控制列表（ACL），避免下次重新授权
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data()] as CFDictionary)
        if updateStatus == errSecItemNotFound {
            return
        }
        if updateStatus != errSecSuccess {
            SecItemDelete(query as CFDictionary)
        }
    }
}
