import Foundation
import FreefallClient
import Security

/// The app was called Freefall (bundle id ai.freefall.app). On the first
/// launch as Hop, everything the user had carries over:
///
/// * folders move to their new names and the old path becomes a symlink to
///   the new one, so anything still using an old path keeps working;
/// * settings are copied from the old defaults domain;
/// * API keys are copied from the old Keychain service (macOS may ask once
///   to allow Hop to read them, since the old items belong to Freefall).
///
/// Nothing old is deleted. Runs before AppState reads anything.
enum HopMigration {
    static let legacyBundleID = "ai.freefall.app"
    static let legacyKeychainService = "ai.freefall.app"
    static let doneKey = "migratedFromFreefall"

    static func run(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    defaults: UserDefaults = .standard) {
        moveFolders(home: home)
        guard !defaults.bool(forKey: doneKey) else { return }
        copyDefaults(into: defaults)
        copyKeychain()
        defaults.set(true, forKey: doneKey)
    }

    /// Old path -> new path, relative to the home folder.
    static let folders: [(String, String)] = [
        ("Library/Application Support/Freefall", "Library/Application Support/Hop"),
        ("Library/Logs/Freefall", "Library/Logs/Hop"),
        (".freefall", ".hop"),
        (".config/freefall", ".config/hop"),
    ]

    /// Moves each old folder to its new name and leaves a symlink behind.
    /// Never merges: when both exist, both stay as they are.
    static func moveFolders(home: URL, fm: FileManager = .default) {
        for (old, new) in folders {
            let from = home.appendingPathComponent(old), to = home.appendingPathComponent(new)
            guard let attrs = try? fm.attributesOfItem(atPath: from.path),
                  attrs[.type] as? FileAttributeType == .typeDirectory,
                  !fm.fileExists(atPath: to.path) else { continue }
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: from, to: to)
                try fm.createSymbolicLink(at: from, withDestinationURL: to)
            } catch {
                NSLog("Hop: could not move \(old) to \(new): \(error.localizedDescription)")
            }
        }
    }

    static func copyDefaults(into defaults: UserDefaults, from domain: String = legacyBundleID) {
        guard let old = defaults.persistentDomain(forName: domain) else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    static func copyKeychain() {
        guard KeychainStore.service != legacyKeychainService else { return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: legacyKeychainService,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let items = out as? [[String: Any]] else { return }
        for account in items.compactMap({ $0[kSecAttrAccount as String] as? String }) where !KeychainStore.has(account: account) {
            let read: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: legacyKeychainService,
                                       kSecAttrAccount as String: account, kSecReturnData as String: true,
                                       kSecMatchLimit as String: kSecMatchLimitOne]
            var data: CFTypeRef?
            guard SecItemCopyMatching(read as CFDictionary, &data) == errSecSuccess,
                  let d = data as? Data, let value = String(data: d, encoding: .utf8), !value.isEmpty else { continue }
            KeychainStore.save(value, account: account)
        }
    }
}
