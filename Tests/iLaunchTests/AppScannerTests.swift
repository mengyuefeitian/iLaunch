import Foundation
import Testing
@testable import iLaunch

@Test func scannerReadsMinimalAppBundle() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let appURL = root.appendingPathComponent("Example.app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = contents.appendingPathComponent("Info.plist")
    try """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key>
      <string>com.example.Example</string>
      <key>CFBundleName</key>
      <string>Example</string>
      <key>CFBundleShortVersionString</key>
      <string>2.5</string>
    </dict>
    </plist>
    """.data(using: .utf8)!.write(to: plist)

    let scanner = AppScanner(finderNameProvider: { _ in nil })
    let records = scanner.scan(
        directories: [root],
        now: Date(timeIntervalSince1970: 20)
    )

    #expect(records.count == 1)
    #expect(records[0].id == "bundle:com.example.Example")
    #expect(records[0].name == "Example")
    #expect(records[0].version == "2.5")
    #expect(records[0].isMissing == false)
}

@Test func scannerPrefersFinderDisplayNameOverBundleName() throws {
    let root = try makeSyntheticApp(name: "Example", bundleName: "WeChat")
    // Two identical bundles (e.g. WeChat.app and WeChat2.app) share the same
    // CFBundleDisplayName; only the Finder/Spotlight name keeps them apart.
    let scanner = AppScanner(finderNameProvider: { url in
        url.lastPathComponent == "Example.app" ? "微信" : nil
    })

    let records = scanner.scan(directories: [root], now: Date(timeIntervalSince1970: 20))

    #expect(records.count == 1)
    #expect(records[0].name == "微信")
}

@Test func scannerStripsAppSuffixFromFinderDisplayName() throws {
    let root = try makeSyntheticApp(name: "Example", bundleName: "WeChat")
    let scanner = AppScanner(finderNameProvider: { _ in "WeChat2.app" })

    let records = scanner.scan(directories: [root], now: Date(timeIntervalSince1970: 20))

    #expect(records.count == 1)
    #expect(records[0].name == "WeChat2")
}

@Test func scannerFallsBackToBundleNameWhenFinderNameUnavailable() throws {
    let root = try makeSyntheticApp(name: "Example", bundleName: "FallbackName")
    let scanner = AppScanner(finderNameProvider: { _ in nil })

    let records = scanner.scan(directories: [root], now: Date(timeIntervalSince1970: 20))

    #expect(records.count == 1)
    #expect(records[0].name == "FallbackName")
}

/// Regression test: AppScanner used to silently swallow FileManager errors
/// per directory (`try?`), contributing zero records for that directory with
/// no signal that anything went wrong. A caller merging that into an
/// existing layout (pruneApps) could not tell "this directory legitimately
/// has no apps" from "this directory failed to enumerate" — and treated
/// both the same, wiping any layout entries that happened to live in the
/// failed directory even though every OTHER configured directory scanned
/// fine. The scan must report which directories failed so callers can
/// distinguish the two cases.
@Test func scanReportsFailedDirectoriesWithoutLosingOtherResults() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let appURL = root.appendingPathComponent("Example.app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    try """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key>
      <string>com.example.Example</string>
      <key>CFBundleName</key>
      <string>Example</string>
    </dict>
    </plist>
    """.data(using: .utf8)!.write(to: contents.appendingPathComponent("Info.plist"))

    let missingDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("does-not-exist-\(UUID().uuidString)")

    let scanner = AppScanner()
    let result = scanner.scanAll(directories: [root, missingDirectory])

    #expect(result.records.count == 1, "the directory that scanned fine must still contribute its apps")
    #expect(result.failedDirectories == [missingDirectory.path])
}

/// Regression test: unlike the top-level `contentsOfDirectory` calls, the
/// nested `FileManager.enumerator(at:)` calls used to group apps inside a
/// directory-folder (e.g. `/Applications/Python 3.13`) and to walk `/System`
/// trees passed no `errorHandler`. Per Apple's documented behavior, without
/// one, a permission error on a subdirectory silently stops descent into
/// just that subtree — the enumerator returns fewer items with no thrown
/// error and no nil result. That subtree's apps vanished from `records` with
/// nothing recorded in `failedDirectories`, so `applyScanResult`'s safety
/// guard (added in cc80274/0876a08) never caught it: `pruneApps` treated the
/// apps as uninstalled and silently wiped them from the user's folder. This
/// reproduces with a real permission-denied subdirectory (chmod 000).
@Test func scanReportsFailedDirectoryForUnreadableNestedFolder() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        // Restore permissions before cleanup so removal doesn't fail.
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: root.appendingPathComponent("BigFolder").path
        )
        try? FileManager.default.removeItem(at: root)
    }

    let bigFolder = root.appendingPathComponent("BigFolder", isDirectory: true)
    try FileManager.default.createDirectory(at: bigFolder, withIntermediateDirectories: true)
    try makeSyntheticApp(named: "AppB", bundleID: "com.example.AppB", in: bigFolder)
    try makeSyntheticApp(named: "AppC", bundleID: "com.example.AppC", in: bigFolder)

    // Deny read/execute on BigFolder so its contents can't be enumerated —
    // simulating a TCC permission that hasn't fully propagated yet right
    // after granting "App Management" and restarting.
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: bigFolder.path)

    let scanner = AppScanner()
    let result = scanner.scanAll(directories: [root])

    // $TMPDIR is under /var, which FileManager's errorHandler reports
    // resolved to /private/var — compare on the stable suffix instead.
    #expect(
        result.failedDirectories.contains { $0.hasSuffix("/BigFolder") },
        "an unreadable nested folder must be reported as failed, not silently treated as empty"
    )
}

/// Writes a minimal synthetic `.app` bundle named `name` directly inside `directory`.
private func makeSyntheticApp(named name: String, bundleID: String, in directory: URL) throws {
    let appURL = directory.appendingPathComponent("\(name).app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    try """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key>
      <string>\(bundleID)</string>
      <key>CFBundleName</key>
      <string>\(name)</string>
    </dict>
    </plist>
    """.data(using: .utf8)!.write(to: contents.appendingPathComponent("Info.plist"))
}

/// Regression test: updaters (WorkBuddy, Sparkle, …) stage the incoming
/// version in a hidden sibling of the app while they swap bundles
/// (`/Applications/.WorkBuddy.app.installing.<ver>/`). The top-level
/// `contentsOfDirectory` listed it, so a scan during an update saw two
/// copies of every bundle id and demoted each from `bundle:` to `path:`
/// ids. The layout treated that as an uninstall plus a fresh install and
/// pushed the updated app to the end of the grid — and the staging
/// directory, once grouped as a folder, stayed behind as an empty tile.
@Test func scannerIgnoresHiddenUpdaterStagingDirectory() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try makeSyntheticApp(named: "WorkBuddy", bundleID: "com.example.WorkBuddy", in: root)
    let staging = root.appendingPathComponent(".WorkBuddy.app.installing.5.8.2.41111488", isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    try makeSyntheticApp(named: "WorkBuddy", bundleID: "com.example.WorkBuddy", in: staging)
    try makeSyntheticApp(named: "Helper", bundleID: "com.example.WorkBuddy.helper", in: staging)

    let scanner = AppScanner(finderNameProvider: { _ in nil })
    let result = scanner.scanAll(directories: [root])

    #expect(result.records.map(\.id) == ["bundle:com.example.WorkBuddy"])
    #expect(result.directoryFolders.isEmpty, "the staging directory must not become a folder")
}

/// Creates a temp directory containing one synthetic `.app` bundle whose
/// `CFBundleName` can differ from the file name.
private func makeSyntheticApp(name: String, bundleName: String) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let appURL = root.appendingPathComponent("\(name).app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = contents.appendingPathComponent("Info.plist")
    try """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key>
      <string>com.example.\(name)</string>
      <key>CFBundleName</key>
      <string>\(bundleName)</string>
    </dict>
    </plist>
    """.data(using: .utf8)!.write(to: plist)
    return root
}

@Test func scannerFollowsSymlinkedAppBundle() throws {
    // Mirrors /Applications/Safari.app -> ../System/Cryptexes/App/.../Safari.app
    let outside = try makeSyntheticApp(name: "Example", bundleName: "Example")
    let scanned = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: scanned, withIntermediateDirectories: true)
    let link = scanned.appendingPathComponent("Example.app")
    try FileManager.default.createSymbolicLink(
        at: link,
        withDestinationURL: outside.appendingPathComponent("Example.app")
    )

    let scanner = AppScanner(finderNameProvider: { _ in nil })
    let records = scanner.scan(directories: [scanned], now: Date(timeIntervalSince1970: 20))

    #expect(records.count == 1)
    #expect(records.first?.name == "Example")
    // Path stays under the scanned directory (not the symlink target).
    #expect(records.first?.path.hasSuffix("\(scanned.lastPathComponent)/Example.app") == true)
}

/// Regression test: the hidden-entry skip must be about dot-prefixed names,
/// not the Finder hidden flag. /Applications/Safari.app is a symlink that
/// carries the `hidden` flag so Finder shows Safari only once; an
/// `isHidden`-based skip made Safari vanish from the launcher.
@Test func scannerFollowsSymlinkedAppThatCarriesTheFinderHiddenFlag() throws {
    let outside = try makeSyntheticApp(name: "Safari", bundleName: "Safari")
    let scanned = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: scanned, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: scanned)
        try? FileManager.default.removeItem(at: outside)
    }
    let link = scanned.appendingPathComponent("Safari.app")
    try FileManager.default.createSymbolicLink(
        at: link,
        withDestinationURL: outside.appendingPathComponent("Safari.app")
    )
    // UF_HIDDEN on the link itself (not its target), like /Applications/Safari.app.
    guard lchflags(link.path, 0x8000) == 0 else {
        Issue.record("could not set the hidden flag on the symlink")
        return
    }
    #expect(try link.resourceValues(forKeys: [.isHiddenKey]).isHidden == true, "precondition: the link must read as hidden")

    let scanner = AppScanner(finderNameProvider: { _ in nil })
    let records = scanner.scan(directories: [scanned], now: Date(timeIntervalSince1970: 20))

    #expect(records.map(\.id) == ["bundle:com.example.Safari"])
}

@Test func scannerFollowsSymlinkedFolderOfApps() throws {
    let outside = try makeSyntheticApp(name: "One", bundleName: "One")
    try makeSyntheticApp(named: "Two", bundleID: "com.example.Two", in: outside)
    let scanned = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: scanned, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
        at: scanned.appendingPathComponent("Suite"),
        withDestinationURL: outside
    )

    let scanner = AppScanner(finderNameProvider: { _ in nil })
    let result = scanner.scanAll(directories: [scanned], now: Date(timeIntervalSince1970: 20))

    #expect(result.records.count == 2)
    #expect(result.directoryFolders.count == 1)
}
