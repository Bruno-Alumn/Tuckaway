import Carbon
import XCTest
@testable import Tuckaway

final class GlobalShortcutTests: XCTestCase {
    private let currentCharacter = GlobalKeybindPreferences.currentCharacter

    override func setUp() {
        super.setUp()
        GlobalKeybindPreferences.currentCharacter = { _ in nil }
    }

    override func tearDown() {
        GlobalKeybindPreferences.currentCharacter = currentCharacter
        super.tearDown()
    }

    // Recorded on a QWERTY keyboard, then switched to AZERTY.
    func testALabelFollowsTheKeyboardLayout() {
        let recorded = shortcut(flags: 1 << 8)
        XCTAssertEqual(recorded.description, "A")
        GlobalKeybindPreferences.currentCharacter = { $0 == 0 ? "q" : "?" }
        XCTAssertEqual(recorded.description, "Q")
        XCTAssertEqual(shortcut(keyCode: 79).description, "F18", "keys with a name of their own keep it")
        GlobalKeybindPreferences.currentCharacter = { _ in "ß" }
        XCTAssertEqual(recorded.description, "ß")
    }

    private func layoutData(_ id: String) throws -> Data {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        let property = try XCTUnwrap(sources?.first.flatMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) })
        return Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    }

    func testCharactersComeFromTheLayout() throws {
        let us = try layoutData("com.apple.keylayout.US"), french = try layoutData("com.apple.keylayout.French")
        XCTAssertEqual(KeyboardLayout.character(for: 0, layout: us), "a")
        XCTAssertEqual(KeyboardLayout.character(for: 0, layout: french), "q")
        XCTAssertEqual(KeyboardLayout.character(for: 33, layout: french), "^", "a dead key shows its accent")
        XCTAssertNil(KeyboardLayout.character(for: 53, layout: us), "Esc types nothing to show")
    }

    func testTheShortcutTitlesAreReadAgain() {
        let previous = Preferences.globalKey
        defer { Preferences.globalKey = previous }
        Preferences.globalKey = shortcut(flags: 1 << 8)
        let model = GeneralSettingsModel()
        model.refreshShortcutTitles()
        XCTAssertEqual(model.shortcutTitle, "A")
        GlobalKeybindPreferences.currentCharacter = { _ in "q" }
        model.refreshShortcutTitles()
        XCTAssertEqual(model.shortcutTitle, "Q")
    }

    func testARefusedShortcutSaysWhy() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let model = GeneralSettingsModel()
        model.recordingKind = .find
        model.refuseRecording()
        XCTAssertEqual(model.refusedShortcut, .find)
        XCTAssertEqual(said, [GeneralSettingsModel.refusedShortcutMessage])
    }

    private func shortcut(keyCode: UInt32 = 0, flags: UInt32 = 0,
                          function: Bool = false, capsLock: Bool = false) -> GlobalKeybindPreferences {
        GlobalKeybindPreferences(function: function, control: false, command: false,
                                shift: false, option: false, capsLock: capsLock,
                                carbonFlags: flags, characters: "a", keyCode: keyCode)
    }

    func testOrdinaryTypingModifiersAreRejected() {
        XCTAssertFalse(shortcut().isValidGlobalShortcut)
        XCTAssertFalse(shortcut(flags: 1 << 9).isValidGlobalShortcut)
        XCTAssertFalse(shortcut(flags: 1 << 10, capsLock: true).isValidGlobalShortcut)
        XCTAssertFalse(shortcut(function: true).isValidGlobalShortcut)
    }

    func testCarbonShortcutModifiersAreAccepted() {
        for flags: UInt32 in [1 << 8, 1 << 11, 1 << 12, (1 << 8) | (1 << 9)] {
            XCTAssertTrue(shortcut(flags: flags).isValidGlobalShortcut)
        }
    }

    func testStandaloneFunctionKeyIsAccepted() {
        XCTAssertTrue(shortcut(keyCode: 79).isValidGlobalShortcut)
    }

    // They were blank or a box, and said Fn for keys pressed without it.
    func testKeysWithoutACharacterHaveAName() {
        for (keyCode, name): (UInt32, String) in [(123, "←"), (124, "→"), (125, "↓"), (126, "↑"), (115, "↖"), (119, "↘"),
                                                  (116, "⇞"), (121, "⇟"), (48, "⇥"), (117, "⌦"), (76, "⌤")] {
            XCTAssertEqual(shortcut(keyCode: keyCode, function: true).description, name)
            XCTAssertFalse(shortcut(keyCode: keyCode, function: true).isValidGlobalShortcut, "\(name) still needs a modifier")
        }
        XCTAssertEqual(shortcut(function: true).description, "FnA")
        XCTAssertEqual(shortcut(keyCode: 79, function: true).description, "F18")
    }

    func testInvalidSavedShortcutIsIgnored() {
        let previous = Preferences.globalKey
        defer { Preferences.globalKey = previous }
        Preferences.globalKey = shortcut(flags: 1 << 9)
        XCTAssertNil(Preferences.globalKey)
    }

    func testInvalidRecordingPreservesSavedShortcut() {
        let previous = Preferences.globalKey
        defer { Preferences.globalKey = previous }
        let saved = shortcut(flags: 1 << 8)
        Preferences.globalKey = saved
        let controller = PreferencesViewController()
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                     timestamp: 0, windowNumber: 0, context: nil,
                                     characters: "a", charactersIgnoringModifiers: "a",
                                     isARepeat: false, keyCode: 0)!
        controller.updateGlobalShortcut(event)
        let shifted = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "A", charactersIgnoringModifiers: "a",
                                       isARepeat: false, keyCode: 0)!
        controller.updateGlobalShortcut(shifted)
        XCTAssertEqual(Preferences.globalKey?.carbonFlags, saved.carbonFlags)
        XCTAssertEqual(Preferences.globalKey?.keyCode, saved.keyCode)
    }

    func testSameComboIgnoresCharacters() {
        let commandH = shortcut(keyCode: 4, flags: 1 << 8)
        let sameKeys = GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false,
                                                capsLock: false, carbonFlags: 1 << 8, characters: "H", keyCode: 4)
        XCTAssertTrue(commandH.isSameCombo(as: sameKeys))
        XCTAssertFalse(commandH.isSameCombo(as: shortcut(keyCode: 4, flags: (1 << 8) | (1 << 9))))
        XCTAssertFalse(commandH.isSameCombo(as: shortcut(keyCode: 5, flags: 1 << 8)))
    }

    func testAProfileShortcutCantReuseAnotherShortcutsKeys() {
        let commandH = shortcut(keyCode: 4, flags: 1 << 8)
        let commandJ = shortcut(keyCode: 38, flags: 1 << 8)
        let saved: [(ShortcutKind, GlobalKeybindPreferences)] = [(.toggle, commandH), (.profile("Work"), commandJ)]

        XCTAssertTrue(ShortcutKind.conflicts(commandH, recording: .profile("Home"), with: saved))
        XCTAssertTrue(ShortcutKind.conflicts(commandJ, recording: .profile("Home"), with: saved))
        XCTAssertTrue(ShortcutKind.conflicts(commandJ, recording: .find, with: saved))
        // Re-recording a profile's own keys is fine.
        XCTAssertFalse(ShortcutKind.conflicts(commandJ, recording: .profile("Work"), with: saved))
    }

    func testProfileShortcutsRoundTripAndDropInvalidOnes() {
        let previous = UserDefaults.standard.data(forKey: UserDefaults.Key.profileShortcuts)
        defer { UserDefaults.standard.set(previous, forKey: UserDefaults.Key.profileShortcuts) }
        let commandJ = shortcut(keyCode: 38, flags: 1 << 8)

        Preferences.profileShortcuts = ["Work": commandJ, "Typing": shortcut(flags: 1 << 9)]

        XCTAssertEqual(Array(Preferences.profileShortcuts.keys), ["Work"])
        XCTAssertTrue(Preferences.profileShortcuts["Work"]?.isSameCombo(as: commandJ) == true)
    }
}
