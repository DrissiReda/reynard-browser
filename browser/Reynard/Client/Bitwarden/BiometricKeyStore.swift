//
//  BiometricKeyStore.swift
//  Reynard
//
//  Stores the Bitwarden user key in the iOS Keychain, readable only after Face ID.
//  The item uses `.biometryCurrentSet`, so enrolling a new face or removing
//  biometrics invalidates it and forces re-enrollment with the master password.
//

import Foundation
import LocalAuthentication
import Security

enum BiometricKeyStoreError: Error {
    case unavailable          // no biometrics enrolled, or no biometric hardware
    case cancelled            // user cancelled or authentication failed
    case notFound
    case keychain(OSStatus)
}

struct BiometricKeyStore {
    static let service = "com.minh-ton.Reynard.bitwarden.userkey"
    private var service: String { Self.service }

    /// Biometrics present and usable right now.
    static var isAvailable: Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    /// Store `key` for `account` (the Bitwarden user id). Replaces any existing item.
    /// Writing shows no Face ID prompt. Only reading the key does.
    func store(_ key: Data, account: String) throws {
        guard let ac = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil
        ) else { throw BiometricKeyStoreError.unavailable }

        func attrs(_ acct: String) -> CFDictionary {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: acct,
                kSecValueData as String: key,
                kSecAttrAccessControl as String: ac,
                // Writing must not show the Face ID prompt, so pass a context that allows no interaction.
                kSecUseAuthenticationContext as String: { let c = LAContext(); c.interactionNotAllowed = true; return c }(),
            ] as CFDictionary
        }
        // Add the new key under a temporary account first, so a failed add leaves the old
        // item untouched. Only then swap it into place. An ACL-protected item can't be
        // updated in place without a Face ID prompt.
        let temp = account + ".new"
        try? delete(account: temp)
        let status = SecItemAdd(attrs(temp), nil)
        guard status == errSecSuccess else { throw BiometricKeyStoreError.keychain(status) }
        try? delete(account: account)
        let added = SecItemAdd(attrs(account), nil)
        try? delete(account: temp)
        guard added == errSecSuccess else { throw BiometricKeyStoreError.keychain(added) }
    }

    /// Retrieve the key for `account`, prompting Face ID with `reason`.
    // nonisolated because the SecItem Face ID prompt blocks its thread, so this must run off the main actor.
    nonisolated func load(account: String, reason: String) throws -> Data {
        let ctx = LAContext()
        ctx.localizedReason = reason
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: ctx,
            kSecUseOperationPrompt as String: reason,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        switch status {
        case errSecSuccess:
            guard let data = out as? Data else { throw BiometricKeyStoreError.notFound }
            return data
        case errSecItemNotFound:
            throw BiometricKeyStoreError.notFound
        case errSecUserCanceled, errSecAuthFailed:
            throw BiometricKeyStoreError.cancelled
        default:
            throw BiometricKeyStoreError.keychain(status)
        }
    }

    func has(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail, // fail instead of prompting
            kSecReturnData as String: false,
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    func delete(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BiometricKeyStoreError.keychain(status)
        }
    }
}
