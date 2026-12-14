import Foundation

protocol F4OwnershipStore {
    func string(forKey defaultName: String) -> String?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: F4OwnershipStore {}

final class F4KeyMapping {
    /// Runs `/usr/bin/hidutil` with the given arguments; nil if it could not be launched.
    typealias Runner = ([String]) -> (status: Int32, output: String)?

    enum Outcome: Equatable {
        case applied
        /// hidutil ran fine but no Apple keyboard matched, so there is nothing to remap.
        case noAppleKeyboard
        case failed(String)
    }

    private typealias Mapping = [UInt64: UInt64]

    private enum Reading {
        case mapping(Mapping)
        case noAppleKeyboard
        case failed(String)
    }

    private let matching = #"{"VendorID":1452,"PrimaryUsagePage":1,"PrimaryUsage":6}"#
    private let sources: [UInt64] = [0xFF0100000004, 0xC000002A2, 0xC00000221]
    private let sourceKey = "HIDKeyboardModifierMappingSrc"
    private let targetKey = "HIDKeyboardModifierMappingDst"
    private let ownershipKey = "iLaunch.appliedF4MappingTarget"
    private var previous: Mapping?
    private var applied: Mapping?
    private let runner: Runner
    private let store: F4OwnershipStore
    private let legacyConfigExists: () -> Bool

    init(
        runner: @escaping Runner = F4KeyMapping.runHidutil,
        store: F4OwnershipStore = UserDefaults.standard,
        legacyConfigExists: @escaping () -> Bool = F4KeyMapping.installedLegacyConfigExists
    ) {
        self.runner = runner
        self.store = store
        self.legacyConfigExists = legacyConfigExists
    }

    static var standardFunctionKeys: Bool {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        return global?["com.apple.keyboard.fnState"] as? Bool ?? false
    }

    func apply(standardFunctionKeys: Bool, refresh: Bool = false) -> Outcome {
        let outcome = performApply(standardFunctionKeys: standardFunctionKeys, refresh: refresh)
        DiagLog.write("f4: apply standardFunctionKeys=\(standardFunctionKeys) refresh=\(refresh) outcome=\(outcome)")
        return outcome
    }

    private func performApply(standardFunctionKeys: Bool, refresh: Bool) -> Outcome {
        if applied != nil && !refresh { return .applied }
        var current: Mapping
        switch readMapping() {
        case .mapping(let mapping): current = mapping
        case .noAppleKeyboard:
            // The keyboard we remapped may have been unplugged since.
            applied = nil
            previous = nil
            return .noAppleKeyboard
        case .failed(let reason): return .failed(reason)
        }
        if let saved = store.string(forKey: ownershipKey),
           let ownedTarget = UInt64(saved) {
            for source in sources where current[source] == ownedTarget {
                current.removeValue(forKey: source)
            }
        }
        let legacy = [sources[0]: UInt64(0x70000003D), sources[1]: UInt64(0x70000003D)]
        if current == legacy, legacyConfigExists() {
            current = [:]
        }
        guard sources.allSatisfy({ current[$0] == nil }) else { return .failed("a source key is already mapped by something else") }
        let target: UInt64 = standardFunctionKeys ? 0x70000006F : 0x70000003D
        var updated = current
        for source in sources { updated[source] = target }
        guard writeMapping(updated) else { return .failed("hidutil write failed") }
        guard currentMapping() == updated else { return .failed("written mapping did not read back") }
        store.set(String(target), forKey: ownershipKey)
        previous = current
        applied = updated
        return .applied
    }

    func restore() {
        guard let applied, let previous else { return }
        if var current = currentMapping() {
            for source in sources where current[source] == applied[source] {
                current[source] = previous[source]
            }
            if writeMapping(current), currentMapping() == current {
                store.removeObject(forKey: ownershipKey)
            }
        }
        self.applied = nil
        self.previous = nil
    }

    private func currentMapping() -> Mapping? {
        guard case .mapping(let mapping) = readMapping() else { return nil }
        return mapping
    }

    private func readMapping() -> Reading {
        guard let output = run(["--get", "UserKeyMapping"]) else { return .failed("hidutil read failed") }
        // hidutil exits 0 and prints nothing (at most the column titles) when no device matches.
        let body = output.replacingOccurrences(
            of: #"(?m)^RegistryID\s+Key\s+Value\s*$"#, with: "", options: .regularExpression
        )
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .noAppleKeyboard }
        let unparseable = Reading.failed("unparseable hidutil output")
        guard let header = try? NSRegularExpression(pattern: #"(?m)^[0-9a-fA-F]+\s+UserKeyMapping[ \t]+"#)
        else { return unparseable }
        let text = output as NSString
        let matches = header.matches(in: output, range: NSRange(location: 0, length: text.length))
        var common: Mapping?
        for (index, match) in matches.enumerated() {
            let start = NSMaxRange(match.range)
            let end = index + 1 == matches.count ? text.length : matches[index + 1].range.location
            let value = text.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var mapping: Mapping = [:]
            if value != "(null)" {
                guard let rows = (try? PropertyListSerialization.propertyList(
                    from: Data(value.utf8), format: nil
                )) as? [[String: String]] else { return unparseable }
                for row in rows {
                    guard let source = row[sourceKey].flatMap({ UInt64($0) }),
                          let target = row[targetKey].flatMap({ UInt64($0) }) else { return unparseable }
                    mapping[source] = target
                }
            }
            if let common, common != mapping { return .failed("keyboards report different mappings") }
            common = mapping
        }
        guard let common else { return unparseable }
        return .mapping(common)
    }

    private func writeMapping(_ mapping: Mapping) -> Bool {
        let rows = mapping.map { [sourceKey: $0.key, targetKey: $0.value] }
        guard let data = try? JSONSerialization.data(withJSONObject: ["UserKeyMapping": rows])
        else { return false }
        return run(["--set", String(decoding: data, as: UTF8.self)]) != nil
    }

    private func run(_ arguments: [String]) -> String? {
        let operation = arguments.first ?? ""
        guard let result = runner(["property", "--matching", matching] + arguments) else {
            DiagLog.write("f4: hidutil \(operation) could not be launched")
            return nil
        }
        let isEmpty = result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        DiagLog.write("f4: hidutil \(operation) exit=\(result.status) outputEmpty=\(isEmpty)")
        return result.status == 0 ? result.output : nil
    }

    private static func installedLegacyConfigExists() -> Bool {
        let config = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.local.ilaunch-f4.plist")
        return FileManager.default.fileExists(atPath: config.path)
    }

    private static func runHidutil(_ arguments: [String]) -> (status: Int32, output: String)? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        process.standardOutput = output
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
