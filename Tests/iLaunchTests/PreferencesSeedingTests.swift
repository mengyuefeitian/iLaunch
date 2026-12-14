import Carbon
import Foundation
import Testing
@testable import iLaunch

private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ilaunch-seed-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func store(in directory: URL) -> PreferencesStore {
    PreferencesStore(fileStore: JSONFileStore<UserPreferences>(
        url: directory.appendingPathComponent("preferences.json")
    ))
}

@Test func upgradeWithoutPreferencesKeepsOptionSpace() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data("{}".utf8).write(to: directory.appendingPathComponent("layout.json"))

    try PreferencesStore.seedIfMissing(in: directory)

    var expected = UserPreferences.default
    expected.hotKeyCode = UInt32(kVK_Space)
    expected.hotKeyModifiers = UInt32(optionKey)
    #expect(try store(in: directory).load() == expected)
}

@Test func freshInstallPersistsDefaultsSoTheSecondLaunchIsNotTreatedAsAnUpgrade() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let preferencesURL = directory.appendingPathComponent("preferences.json")

    try PreferencesStore.seedIfMissing(in: directory)
    #expect(FileManager.default.fileExists(atPath: preferencesURL.path))
    #expect(try store(in: directory).load() == .default)

    // The first launch's scan writes layout.json; the second launch must keep F4.
    try Data("{}".utf8).write(to: directory.appendingPathComponent("layout.json"))
    try PreferencesStore.seedIfMissing(in: directory)
    #expect(try store(in: directory).load() == .default)
}

@Test func existingPreferencesAreLeftUntouched() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let preferencesURL = directory.appendingPathComponent("preferences.json")
    let original = Data("not even json".utf8)
    try original.write(to: preferencesURL)
    try Data("{}".utf8).write(to: directory.appendingPathComponent("layout.json"))

    try PreferencesStore.seedIfMissing(in: directory)

    #expect(try Data(contentsOf: preferencesURL) == original)
    #expect(!FileManager.default.fileExists(atPath: preferencesURL.appendingPathExtension("bak").path))
}
