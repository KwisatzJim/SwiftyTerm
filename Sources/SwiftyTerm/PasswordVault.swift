import Foundation
import Security

struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        if status == errSecDuplicateItem { return "A password with that name already exists." }
        return SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)."
    }
}

actor PasswordVault {
    private let service: String

    init(service: String = "local.swiftyterm.app.passwords") {
        self.service = service
    }

    func names() throws -> [String] {
        var query = item()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let entries = result as? [[String: Any]] else { throw KeychainError(status: errSecDecode) }
        return entries.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    func add(name: String, password: Data) throws {
        var attributes = item(name: name)
        attributes[kSecAttrLabel as String] = "SwiftyTerm – \(name)"
        attributes[kSecValueData as String] = password
        try check(SecItemAdd(attributes as CFDictionary, nil))
    }

    func update(name: String, password: Data) throws {
        let attributes = [kSecValueData as String: password]
        try check(SecItemUpdate(item(name: name) as CFDictionary, attributes as CFDictionary))
    }

    func remove(name: String) throws {
        try check(SecItemDelete(item(name: name) as CFDictionary))
    }

    func read(name: String) throws -> Data {
        var query = item(name: name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        try check(SecItemCopyMatching(query as CFDictionary, &result))
        guard let password = result as? Data else { throw KeychainError(status: errSecDecode) }
        return password
    }

    private func item(name: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        query[kSecAttrAccount as String] = name
        return query
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw KeychainError(status: status) }
    }
}
