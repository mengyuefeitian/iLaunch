import AppKit
import Carbon
import Testing
@testable import iLaunch

private let functionKeyCodes = [
    kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
    kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
]

@Test func acceptsBareFunctionKeys() {
    for keyCode in functionKeyCodes {
        #expect(HotKeyCapture.isValid(keyCode: UInt32(keyCode), modifiers: 0), "keyCode \(keyCode)")
    }
}

@Test func rejectsOtherKeysWithoutAModifier() {
    for keyCode in [kVK_ANSI_K, kVK_Space, kVK_Return, kVK_Tab, kVK_LeftArrow] {
        #expect(!HotKeyCapture.isValid(keyCode: UInt32(keyCode), modifiers: 0), "keyCode \(keyCode)")
    }
}

@Test func reservesEscapeWithAndWithoutModifiers() {
    #expect(!HotKeyCapture.isValid(keyCode: UInt32(kVK_Escape), modifiers: 0))
    #expect(!HotKeyCapture.isValid(keyCode: UInt32(kVK_Escape), modifiers: UInt32(cmdKey)))
}

@Test func acceptsAnyOtherKeyWithAModifier() {
    #expect(HotKeyCapture.isValid(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)))
    #expect(HotKeyCapture.isValid(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey)))
}

@Test func labelsExtendedFunctionKeys() {
    let extended = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    for (index, keyCode) in extended.enumerated() {
        #expect(HotKeyCapture.displayString(keyCode: UInt32(keyCode), modifiers: 0) == "F\(13 + index)")
    }
}

@Test func translatesCommandAndOptionModifierFlags() {
    let flags: NSEvent.ModifierFlags = [.command, .option]
    #expect(HotKeyCapture.carbonModifiers(from: flags) == UInt32(cmdKey) | UInt32(optionKey))
}

@Test func translatesNoModifierFlagsToZero() {
    #expect(HotKeyCapture.carbonModifiers(from: []) == 0)
}

@Test func displaysOptionSpace() {
    #expect(HotKeyCapture.displayString(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) == "⌥Space")
}

@Test func displaysCommandShiftReturn() {
    let modifiers = UInt32(cmdKey) | UInt32(shiftKey)
    #expect(HotKeyCapture.displayString(keyCode: UInt32(kVK_Return), modifiers: modifiers) == "⇧⌘Return")
}
