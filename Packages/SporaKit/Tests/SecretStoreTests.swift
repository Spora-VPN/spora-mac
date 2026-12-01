import XCTest
import Security
@testable import SporaKit

/// A Keychain in memory.
private final class FakeKeychain: Keychain {
    var items: [String: Data] = [:]
    var readFailure: OSStatus?
    var writeStatus: OSStatus = errSecSuccess

    func read(service: String, account: String) -> KeychainRead {
        if let readFailure { return .failed(readFailure) }
        return items["\(service)/\(account)"].map { .found($0) } ?? .notFound
    }

    func write(_ data: Data, service: String, account: String) -> OSStatus {
        if writeStatus == errSecSuccess { items["\(service)/\(account)"] = data }
        return writeStatus
    }

    func delete(service: String, account: String) -> OSStatus {
        items.removeValue(forKey: "\(service)/\(account)") == nil ? errSecItemNotFound : errSecSuccess
    }
}

final class SecretStoreTests: XCTestCase {
    private let service = "to.spora.macos.tests"
    private var dir: URL!
    private var keychain: FakeKeychain!
    private let secret = Data("secret".utf8)

    override func setUp() {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SecretStoreTests-\(UUID().uuidString)", isDirectory: true)
        keychain = FakeKeychain()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func store(keychain: Keychain?) -> SecretStore {
        SecretStore(service: service, fileDir: dir, keychain: keychain)
    }

    private func file(_ id: String) -> URL { dir.appendingPathComponent("\(id).bin") }

    private func permissions(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
    }

    /// An unsigned or ad-hoc build (no access group): 0600 files.
    func testUnentitledBuildKeepsToFiles() {
        let s = store(keychain: nil)
        XCTAssertTrue(s.save(secret, for: "a"))
        XCTAssertEqual(permissions(file("a")), 0o600)
        XCTAssertEqual(permissions(dir), 0o700)
        XCTAssertEqual(s.load("a"), secret)
        s.delete("a")
        XCTAssertNil(s.load("a"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("a").path))
    }

    func testKeychainFirstAndNoFileLeft() {
        let s = store(keychain: keychain)
        keychain.writeStatus = errSecMissingEntitlement
        XCTAssertTrue(s.save(Data("before".utf8), for: "a"), "a failed Keychain write falls back to the file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("a").path))
        XCTAssertEqual(s.load("a"), Data("before".utf8))

        keychain.writeStatus = errSecSuccess
        XCTAssertTrue(s.save(secret, for: "a"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("a").path), "the Keychain's copy replaces the file")
        XCTAssertEqual(keychain.items["\(service)/a"], secret)
        XCTAssertEqual(s.load("a"), secret)
    }

    func testFailedKeychainReadFallsBackToTheFile() {
        store(keychain: nil).save(secret, for: "a")
        keychain.readFailure = errSecInteractionNotAllowed
        XCTAssertEqual(store(keychain: keychain).load("a"), secret)
    }

    func testDeleteEmptiesKeychainAndFile() {
        let s = store(keychain: keychain)
        s.save(secret, for: "a")
        // A file an earlier failed write left
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data("stale".utf8).write(to: file("a"))
        s.delete("a")
        XCTAssertTrue(keychain.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("a").path))
        XCTAssertNil(s.load("a"))
    }
}
