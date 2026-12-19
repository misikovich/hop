import Foundation
import Testing
@testable import FreefallApp

/// The rename to Hop moves the old Freefall folders and leaves a link, so
/// nothing that still uses an old path loses its data. It never merges.
@Suite struct HopMigrationTests {
    let fm = FileManager.default

    func tempHome() throws -> URL {
        let home = fm.temporaryDirectory.appendingPathComponent("hop-migration-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    @Test func oldFolderMovesAndLeavesALink() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home) }
        let old = home.appendingPathComponent("Library/Application Support/Freefall")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try "x".write(to: old.appendingPathComponent("brain.json"), atomically: true, encoding: .utf8)

        HopMigration.moveFolders(home: home)

        let new = home.appendingPathComponent("Library/Application Support/Hop/brain.json")
        #expect((try? String(contentsOf: new, encoding: .utf8)) == "x")
        let type = try fm.attributesOfItem(atPath: old.path)[.type] as? FileAttributeType
        #expect(type == .typeSymbolicLink)
        #expect((try? String(contentsOf: old.appendingPathComponent("brain.json"), encoding: .utf8)) == "x")
    }

    @Test func neverMergesWhenBothExist() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home) }
        let old = home.appendingPathComponent(".config/freefall"), new = home.appendingPathComponent(".config/hop")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try fm.createDirectory(at: new, withIntermediateDirectories: true)

        HopMigration.moveFolders(home: home)

        let type = try fm.attributesOfItem(atPath: old.path)[.type] as? FileAttributeType
        #expect(type == .typeDirectory)
    }

    @Test func settingsCopyOnlyFillsWhatIsMissing() throws {
        let suite = "ai.hop.migration-tests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite); store.removePersistentDomain(forName: HopMigration.legacyBundleID + ".tests") }
        store.set("mine", forKey: "provider")
        store.setPersistentDomain(["provider": "old", "wakeEnabled": true], forName: HopMigration.legacyBundleID + ".tests")
        HopMigration.copyDefaults(into: store, from: HopMigration.legacyBundleID + ".tests")
        #expect(store.string(forKey: "provider") == "mine")
        #expect(store.bool(forKey: "wakeEnabled"))
    }
}
