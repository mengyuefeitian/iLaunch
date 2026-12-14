import Carbon
import Foundation

final class PreferencesStore {
    private let fileStore: JSONFileStore<UserPreferences>

    init(fileStore: JSONFileStore<UserPreferences>? = nil) {
        if let fileStore {
            self.fileStore = fileStore
        } else {
            let directory = (try? iLaunchPaths.applicationSupportDirectory())
                ?? FileManager.default.temporaryDirectory
            self.fileStore = JSONFileStore<UserPreferences>(
                url: directory.appendingPathComponent("preferences.json")
            )
        }
    }

    func load() throws -> UserPreferences {
        try fileStore.load(default: .default)
    }

    func save(_ preferences: UserPreferences) throws {
        try fileStore.save(preferences)
    }

    /// One-time startup step for a data directory without preferences.json,
    /// which is only written from the settings page. An existing install
    /// (it has a layout.json) keeps the Option+Space shortcut it was already
    /// using; a fresh one gets the current defaults. Both are persisted so the
    /// next launch can't mistake a fresh install for an upgrade.
    ///
    /// Must run before anything can write layout.json or cache preferences.
    static func seedIfMissing(in directory: URL) throws {
        let preferencesURL = directory.appendingPathComponent("preferences.json")
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: preferencesURL.path) else { return }

        var preferences = UserPreferences.default
        if fileManager.fileExists(atPath: directory.appendingPathComponent("layout.json").path) {
            preferences.hotKeyCode = UInt32(kVK_Space)
            preferences.hotKeyModifiers = UInt32(optionKey)
        }
        try JSONFileStore<UserPreferences>(url: preferencesURL).save(preferences)
    }
}
