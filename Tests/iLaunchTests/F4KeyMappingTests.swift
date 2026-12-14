import Carbon
import Foundation
import Testing
@testable import iLaunch

// Every collaborator here is fake: these tests never run hidutil, register a
// global hotkey or touch real preferences.

private final class FakeHidutil {
    enum Keyboard { case apple, none, broken, garbage, conflicting }

    var keyboard: Keyboard
    var written: [String] = []
    var writeFails = false
    private var rows = "(null)"

    init(_ keyboard: Keyboard) { self.keyboard = keyboard }

    func run(_ arguments: [String]) -> (status: Int32, output: String)? {
        if keyboard == .broken { return (1, "") }
        if let set = arguments.firstIndex(of: "--set") {
            written.append(arguments[set + 1])
            if writeFails { return (1, "") }
            let object = try? JSONSerialization.jsonObject(with: Data(arguments[set + 1].utf8))
            let mapping = (object as? [String: [[String: UInt64]]])?["UserKeyMapping"] ?? []
            rows = "(" + mapping.map { row in
                "{" + row.map { "\($0.key) = \($0.value);" }.joined() + "}"
            }.joined(separator: ",") + ")"
            return (0, "")
        }
        switch keyboard {
        case .none: return (0, "")
        case .garbage: return (0, "something unexpected\n")
        case .conflicting:
            return (0, "RegistryID  Key                   Value\n100000abc   UserKeyMapping   ({HIDKeyboardModifierMappingSrc = 51539608226; HIDKeyboardModifierMappingDst = 1;})\n")
        default:
            return (0, "RegistryID  Key                   Value\n100000abc   UserKeyMapping   \(rows)\n")
        }
    }
}

private final class FakeStore: F4OwnershipStore {
    var values: [String: String] = [:]
    func string(forKey defaultName: String) -> String? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value as? String }
    func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}

private final class FakeHotKeys {
    var active: [Int: (keyCode: UInt32, modifiers: UInt32)] = [:]
    var taken: Set<UInt32> = []
    private var next = 1

    var activeKeyCodes: [UInt32] { active.values.map(\.keyCode) }

    var system: HotKeySystem {
        HotKeySystem(
            register: { [self] keyCode, modifiers, _ in
                if taken.contains(keyCode) { return (OSStatus(eventHotKeyExistsErr), nil) }
                next += 1
                active[next] = (keyCode, modifiers)
                return (noErr, OpaquePointer(bitPattern: next))
            },
            unregister: { [self] ref in active[Int(bitPattern: ref)] = nil }
        )
    }
}

private func mapping(_ hidutil: FakeHidutil, _ store: FakeStore = FakeStore()) -> F4KeyMapping {
    F4KeyMapping(runner: hidutil.run, store: store, legacyConfigExists: { false })
}

private func manager(_ hidutil: FakeHidutil, _ keys: FakeHotKeys, standard: Bool) -> GlobalHotKeyManager {
    GlobalHotKeyManager(
        onToggle: {}, f4Mapping: mapping(hidutil), system: keys.system,
        standardFunctionKeys: { standard }
    )
}

private let f4 = UInt32(kVK_F4)
private let f20 = UInt32(kVK_F20)

@Test func emptyHidutilOutputMeansNoAppleKeyboard() {
    let hidutil = FakeHidutil(.none)
    let store = FakeStore()
    let subject = mapping(hidutil, store)

    #expect(subject.apply(standardFunctionKeys: false, refresh: true) == .noAppleKeyboard)
    subject.restore()
    #expect(hidutil.written.isEmpty)
    #expect(store.values.isEmpty)
}

@Test(arguments: [(false, UInt64(0x70000003D)), (true, UInt64(0x70000006F))])
func appleKeyboardIsRemappedAndRestored(standard: Bool, target: UInt64) throws {
    let hidutil = FakeHidutil(.apple)
    let store = FakeStore()
    let subject = mapping(hidutil, store)

    #expect(subject.apply(standardFunctionKeys: standard) == .applied)
    #expect(hidutil.written.count == 1)
    #expect(hidutil.written[0].contains("\(target)"))
    #expect(Array(store.values.values) == [String(target)])

    subject.restore()
    #expect(hidutil.written.last == #"{"UserKeyMapping":[]}"#)
    #expect(store.values.isEmpty)
}

@Test func realHidutilProblemsAreStillFailures() {
    for keyboard in [FakeHidutil.Keyboard.broken, .garbage, .conflicting] {
        let hidutil = FakeHidutil(keyboard)
        let outcome = mapping(hidutil).apply(standardFunctionKeys: false)
        #expect(outcome != .applied && outcome != .noAppleKeyboard, "\(keyboard)")
        #expect(hidutil.written.isEmpty)
    }
}

@Test func failedWriteIsReportedAndLeavesNoOwnership() {
    let hidutil = FakeHidutil(.apple)
    hidutil.writeFails = true
    let store = FakeStore()

    #expect(mapping(hidutil, store).apply(standardFunctionKeys: false) == .failed("hidutil write failed"))
    #expect(store.values.isEmpty)
}

@Test(arguments: [false, true])
func forceBindWithoutAppleKeyboardRegistersPlainF4(standard: Bool) {
    let keys = FakeHotKeys()
    let subject = manager(FakeHidutil(.none), keys, standard: standard)

    #expect(subject.updateHotKey(keyCode: f4, modifiers: 0, refreshF4: true))
    #expect(keys.activeKeyCodes == [f4])
    #expect(!subject.usesFnF4)
}

@Test(arguments: [false, true])
func storedF4WithoutAppleKeyboardRegistersPlainF4(standard: Bool) {
    let keys = FakeHotKeys()
    let subject = manager(FakeHidutil(.none), keys, standard: standard)

    #expect(subject.updateHotKey(keyCode: f4, modifiers: 0))
    #expect(keys.activeKeyCodes == [f4])
    #expect(!subject.usesFnF4)
}

@Test func forceBindAfterAppleKeyboardLeftDropsFnF4() {
    let keys = FakeHotKeys()
    let hidutil = FakeHidutil(.apple)
    let subject = manager(hidutil, keys, standard: true)
    #expect(subject.updateHotKey(keyCode: f4, modifiers: 0, refreshF4: true))
    #expect(keys.activeKeyCodes == [f20])
    #expect(subject.usesFnF4)

    hidutil.keyboard = .none
    #expect(subject.updateHotKey(keyCode: f4, modifiers: 0, refreshF4: true))
    #expect(keys.activeKeyCodes == [f4])
    #expect(!subject.usesFnF4)
}

@Test func forceBindStillReportsARealFailureAndKeepsThePreviousHotKey() {
    let keys = FakeHotKeys()
    let subject = manager(FakeHidutil(.broken), keys, standard: false)
    #expect(subject.updateHotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)))

    #expect(!subject.updateHotKey(keyCode: f4, modifiers: 0, refreshF4: true))
    #expect(keys.activeKeyCodes == [UInt32(kVK_Space)])
}
