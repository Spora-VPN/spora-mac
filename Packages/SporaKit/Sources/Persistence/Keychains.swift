import Foundation
import Security

/// What `SecretStore` finds in its Keychain for one service and account.
enum KeychainRead: Equatable {
    case found(Data)
    case notFound
    case failed(OSStatus)
}

/// The Keychain `SecretStore` keeps generic passwords in (a protocol, so
/// that tests can stand in for it).
protocol Keychain {
    func read(service: String, account: String) -> KeychainRead
    /// Adds the item, or replaces its bytes.
    func write(_ data: Data, service: String, account: String) -> OSStatus
    func delete(service: String, account: String) -> OSStatus
}

/// The data protection Keychain, in one access group: its items answer the
/// group's entitlement, whatever signature made them.
struct DataProtectionKeychain: Keychain {
    let accessGroup: String

    /// In the first of this process's `keychain-access-groups`. None when it
    /// has none (an unsigned or ad-hoc build): the Keychain would refuse its
    /// writes (errSecMissingEntitlement) while its reads find nothing
    /// (errSecItemNotFound, seen on macOS 26), so the entitlement is what tells.
    ///
    /// iOS has no call that reads the process's entitlements, and no build
    /// without the group: an app's default access group is the first of its
    /// `keychain-access-groups`, which one probe item's attributes name. A
    /// build that may write no item (no entitlement at all) gets none.
    static let ofThisProcess: DataProtectionKeychain? = {
#if os(iOS)
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "to.spora.apple.access-group",
            kSecAttrAccount as String: "probe",
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecReturnAttributes as String: true,
        ]
        var out: CFTypeRef?
        var status = SecItemCopyMatching(probe as CFDictionary, &out)
        if status == errSecItemNotFound {
            status = SecItemAdd(probe as CFDictionary, &out)
        }
        guard status == errSecSuccess,
              let group = (out as? [String: Any])?[kSecAttrAccessGroup as String] as? String,
              !group.isEmpty
        else { return nil }
        return DataProtectionKeychain(accessGroup: group)
#else
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String],
              let group = groups.first, !group.isEmpty
        else { return nil }
        return DataProtectionKeychain(accessGroup: group)
#endif
    }()

    private func query(_ service: String, _ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read(service: String, account: String) -> KeychainRead {
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        switch status {
        case errSecSuccess:
            guard let data = out as? Data else { return .failed(errSecDecode) }
            return .found(data)
        case errSecItemNotFound:
            return .notFound
        default:
            return .failed(status)
        }
    }

    func write(_ data: Data, service: String, account: String) -> OSStatus {
        let q = query(service, account)
        let updated = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard updated == errSecItemNotFound else { return updated }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil)
    }

    func delete(service: String, account: String) -> OSStatus {
        SecItemDelete(query(service, account) as CFDictionary)
    }
}
