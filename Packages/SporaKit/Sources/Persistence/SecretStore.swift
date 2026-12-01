import Foundation
import Security

/// Stores secret bytes (AGENTS.md: "Secrets → the data protection Keychain"):
/// each share's blob (its secret and relay credentials), the key the core's
/// service seals its state with, the relay settings (own relays' tokens). One
/// `service` per kind of secret, one account per item.
///
/// The bytes go to the data protection Keychain, in the access group the app
/// is signed with (`keychain-access-groups`: the team-prefixed App ID,
/// `<team>.to.spora.macos`, the same in the direct download and the App Store
/// build). Its items answer that entitlement, not the code signature that
/// made them: either build, an update or a rebuild reads what another saved,
/// and never meets a prompt.
///
/// A build without that entitlement (unsigned or ad-hoc) keeps the bytes in
/// 0600 files under Application Support/Spora and touches no Keychain; so does
/// any build when a Keychain call fails.
///
/// Never the login Keychain, where builds before this one kept the items
/// (left there, unread): its items answer only the signature that made them,
/// and a read by another waits on macOS's access prompt,
/// `kSecUseAuthenticationUIFail` notwithstanding.
public struct SecretStore {
    private static let tag = "SecretStore"

    private let service: String
    private let fileDir: URL
    private let keychain: Keychain?

    /// - Parameters:
    ///   - service: the Keychain service, e.g. `to.spora.macos.share`.
    ///   - fileDirName: the fallback directory under Application Support/Spora.
    public init(service: String, fileDirName: String) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.init(service: service,
                  fileDir: base.appendingPathComponent("Spora/\(fileDirName)", isDirectory: true),
                  keychain: DataProtectionKeychain.ofThisProcess)
    }

    /// `keychain` nil: no Keychain (an unentitled build).
    init(service: String, fileDir: URL, keychain: Keychain?) {
        self.service = service
        self.fileDir = fileDir
        self.keychain = keychain
    }

    /// Shares' blobs, by connection id.
    public static let shares = SecretStore(service: "to.spora.macos.share", fileDirName: "shares")
    /// Before shares were the core's: a per-share identity, by connection id.
    /// Only read to delete what an older version left.
    static let legacyIdentities = SecretStore(service: "to.spora.macos.identity", fileDirName: "identities")
    /// The key the core's service seals `service.json`'s secrets with.
    public static let serviceKey = SecretStore(service: "to.spora.macos.service-key", fileDirName: "service-key")
    /// The relay settings (own relays' tokens are secrets).
    public static let relaySettings = SecretStore(service: "to.spora.macos.relay-settings", fileDirName: "relay-settings")

    /// Whether the bytes are stored (the Keychain, else the 0600 file).
    @discardableResult
    public func save(_ data: Data, for id: String) -> Bool {
        if let keychain {
            let status = keychain.write(data, service: service, account: id)
            if status == errSecSuccess {
                try? FileManager.default.removeItem(at: fileURL(id))
                return true
            }
            SporaLog.w(Self.tag, "\(service): not saved in the Keychain (\(status)); in a file instead")
        }
        return fileSave(data, for: id)
    }

    public func load(_ id: String) -> Data? {
        if let keychain {
            switch keychain.read(service: service, account: id) {
            case .found(let data):
                return data
            case .notFound:
                break
            case .failed(let status):
                SporaLog.w(Self.tag, "\(service): not read from the Keychain (\(status)); trying the file")
            }
        }
        return fileLoad(id)
    }

    public func delete(_ id: String) {
        _ = keychain?.delete(service: service, account: id)
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    // MARK: File fallback (0600)

    private func fileURL(_ id: String) -> URL {
        fileDir.appendingPathComponent("\(id).bin")
    }

    private func fileSave(_ data: Data, for id: String) -> Bool {
        try? FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let url = fileURL(id)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    private func fileLoad(_ id: String) -> Data? {
        try? Data(contentsOf: fileURL(id))
    }
}
