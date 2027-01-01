import Foundation
import Security

public protocol SecretStore: Sendable {
    func secret(for id: UUID) -> Data?
    func save(_ secret: Data, for id: UUID) throws
    func remove(_ id: UUID)
}
/// Pairing secrets live in the Keychain on this device only and never sync or enter backups.
public struct KeychainSecretStore: SecretStore {
    public struct KeychainError: Error, Sendable { public let status: OSStatus }
    let service: String
    public init(service: String = "dev.krtx.wristdeck.pairing") { self.service = service }
    private func query(_ id: UUID) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString] }
    public func secret(for id: UUID) -> Data? {
        var q = query(id); q[kSecReturnData] = true; var r: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil
    }
    public func save(_ secret: Data, for id: UUID) throws {
        SecItemDelete(query(id) as CFDictionary)
        var q = query(id); q[kSecValueData] = secret; q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let s = SecItemAdd(q as CFDictionary, nil); if s != errSecSuccess { throw KeychainError(status: s) }
    }
    /// Moves a secret saved by an older version to the stricter protection class.
    public func tighten(_ id: UUID) { SecItemUpdate(query(id) as CFDictionary, [kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as CFDictionary) }
    public func remove(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }
}
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock(); private var d: [UUID: Data] = [:]
    public init() {}
    public func secret(for id: UUID) -> Data? { lock.withLock { d[id] } }
    public func save(_ s: Data, for id: UUID) { lock.withLock { d[id] = s } }
    public func remove(_ id: UUID) { _ = lock.withLock { d.removeValue(forKey: id) } }
}
