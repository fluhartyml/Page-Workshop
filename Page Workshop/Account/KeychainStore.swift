//
//  KeychainStore.swift
//  Page Workshop
//
//  // REM: The GitHub token lives ONLY in the Keychain — never in the repo, UserDefaults or logs. Never print it.
//  // REM: Amber 02.001 (b), LOCKED. His words: "Truncating and do i have to get a new token per device or does it
//  // REM: use a container cell?" and "in other words is it persistant across devices". The token is a
//  // REM: synchronizable Keychain item (kSecAttrSynchronizable = true) in the data-protection keychain, so iCloud
//  // REM: Keychain gives every device he is signed in to the same token: one token, not one per device.
//  // REM: Sync itself can only be proven on two real devices on one iCloud account: DOUBLE-CHECK on his devices.
//

import Foundation
import Security

enum KeychainStore {
    private static let service = "Page Workshop GitHub"
    private static let tokenAccount = "token"

    // REM: 2026-11-30 shakedown, build 2 on his Mac: the data-protection keychain failed with -34018
    // REM: (errSecMissingEntitlement) — the Mac app had no keychain access group. Fixed at the cause on 2026-12-13
    // REM: (Claude's advice, 18:42): the Mac build now carries the Keychain Sharing entitlement
    // REM: (keychain-access-groups, Page Workshop.entitlements), and every query sets kSecUseDataProtectionKeychain,
    // REM: which synchronizable items need. No silent login-keychain fallback: a fallback would quietly stop the
    // REM: token syncing and nobody would know. If saving fails, the sign-in screen shows the error.
    private static func baseQuery(account: String, dataProtection: Bool = true) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    static func save(_ token: String) throws {
        let status = saveSynchronizable(token, account: tokenAccount)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        removeLegacyCopies(account: tokenAccount)
    }

    /// Adds (or updates) the synchronizable item.
    private static func saveSynchronizable(_ token: String, account: String) -> OSStatus {
        let data = Data(token.utf8)
        var query = baseQuery(account: account)
        query[kSecAttrSynchronizable as String] = true
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        return status
    }

    /// Reads only the synchronizable item.
    private static func readSynchronizable(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecAttrSynchronizable as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Reads a non-synchronizable copy saved by an earlier build: the data-protection keychain (iOS), and on the
    /// Mac also the login keychain that builds before 2026-12-13 used.
    private static func readLegacy(account: String) -> String? {
        var places = [true]
        #if os(macOS)
        places.append(false)
        #endif
        for dataProtection in places {
            var query = baseQuery(account: account, dataProtection: dataProtection)
            query[kSecAttrSynchronizable as String] = false
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
               let data = result as? Data, let token = String(data: data, encoding: .utf8) {
                return token
            }
        }
        return nil
    }

    private static func removeLegacyCopies(account: String) {
        var old = baseQuery(account: account)
        old[kSecAttrSynchronizable as String] = false
        SecItemDelete(old as CFDictionary)
        #if os(macOS)
        SecItemDelete(baseQuery(account: account, dataProtection: false) as CFDictionary)
        #endif
    }

    static func read() -> String? {
        if let token = readSynchronizable(account: tokenAccount) { return token }
        guard let legacy = readLegacy(account: tokenAccount) else { return nil }
        // REM: Migration (so the update signs nobody out): copy the old token into the synchronizable item, and
        // REM: delete the old copy only AFTER the new item reads back the same token. If anything fails, the old
        // REM: copy stays and he stays signed in; the next launch tries again.
        if saveSynchronizable(legacy, account: tokenAccount) == errSecSuccess,
           readSynchronizable(account: tokenAccount) == legacy {
            removeLegacyCopies(account: tokenAccount)
        }
        return legacy
    }

    static func delete() {
        var query = baseQuery(account: tokenAccount)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(query as CFDictionary)
        removeLegacyCopies(account: tokenAccount)
    }

    #if DEBUG
    /// One-device check for the robot test (-keychainSelfTest): save → read back → delete, on a separate account,
    /// so a real token is never touched. Returns "PASS" or "FAIL <step> <status>". Never includes the value.
    static func selfTest() -> String {
        let account = "selftest"
        let value = UUID().uuidString
        let saved = saveSynchronizable(value, account: account)
        guard saved == errSecSuccess else { return "FAIL save \(saved)" }
        guard readSynchronizable(account: account) == value else { return "FAIL readback" }
        var query = baseQuery(account: account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        let deleted = SecItemDelete(query as CFDictionary)
        guard deleted == errSecSuccess else { return "FAIL delete \(deleted)" }
        guard readSynchronizable(account: account) == nil else { return "FAIL still present" }
        return "PASS"
    }
    #endif
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
        return "Your token couldn't be saved to the Keychain. \(message) (\(status))"
    }
}
