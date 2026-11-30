//
//  KeychainStore.swift
//  Page Workshop
//
//  // REM: The GitHub token lives ONLY in the Keychain — never in the repo, UserDefaults or logs.
//  // REM: iOS keychain on iPhone/iPad; the login keychain in the sandboxed Mac app (see baseQuery).
//

import Foundation
import Security

enum KeychainStore {
    private static let service = "Page Workshop GitHub"
    private static let account = "token"

    // REM: 2026-11-30 shakedown, build 2 on his Mac: the data-protection keychain failed with -34018
    // REM: (missing entitlement) — a Mac app without a provisioning profile has no keychain access
    // REM: group. On the Mac the sandboxed app uses the login keychain instead; iOS is unchanged.
    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        SecItemDelete(baseQuery as CFDictionary)
        var query = baseQuery
        query[kSecValueData as String] = data
        #if os(iOS)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        #endif
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func read() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
        return "Your token couldn't be saved to the Keychain. \(message) (\(status))"
    }
}
