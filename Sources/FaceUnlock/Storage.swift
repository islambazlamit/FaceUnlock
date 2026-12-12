import Foundation
import Security
import OpenDirectory

/// Stores the Mac password in the login keychain (this device only).
enum PasswordStore {
    private static let service = "local.faceunlock"
    private static let account = "login-password"

    static func save(_ password: String) -> Bool {
        delete()
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(password.utf8),
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    /// Checks the password against the current macOS account so we never type a wrong one.
    static func verify(_ password: String) -> Bool {
        guard let node = try? ODNode(session: .default(), type: ODNodeType(kODNodeTypeLocalNodes)),
              let record = try? node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
        else { return false }
        return (try? record.verifyPassword(password)) != nil
    }
}

/// Enrolled ArcFace embeddings, saved to Application Support with owner only permissions.
enum FaceStore {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FaceUnlock", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("faces-arcface.json")
    }

    static func save(_ embeddings: [[Float]]) {
        guard let data = try? JSONEncoder().encode(embeddings) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func load() -> [[Float]] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([[Float]].self, from: data)) ?? []
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
        // Old feature print data from the first version, no longer used.
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent().appendingPathComponent("faces.dat"))
    }
}

enum Settings {
    private static let d = UserDefaults.standard
    static var enabled: Bool { get { d.object(forKey: "enabled") as? Bool ?? true } set { d.set(newValue, forKey: "enabled") } }
    static var liveness: LivenessLevel {
        get { LivenessLevel(rawValue: d.object(forKey: "liveness") as? Int ?? LivenessLevel.light.rawValue) ?? .light }
        set { d.set(newValue.rawValue, forKey: "liveness") }
    }
    /// Ask for Touch ID (or the password) before enrolling, changing the password, disabling or deleting.
    static var guardSettings: Bool { get { d.object(forKey: "guardSettings") as? Bool ?? true } set { d.set(newValue, forKey: "guardSettings") } }
    /// Max cosine distance (1 - similarity) that counts as a match. 0.6 means similarity of at least 0.4.
    /// Lower is stricter. Change with: defaults write local.faceunlock arcThreshold 0.55
    static var threshold: Float { get { d.object(forKey: "arcThreshold") as? Float ?? 0.6 } set { d.set(newValue, forKey: "arcThreshold") } }
}
