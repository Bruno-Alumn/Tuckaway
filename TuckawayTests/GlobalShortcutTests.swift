import Carbon
import XCTest
@testable import Tuckaway

final class GlobalShortcutTests: XCTestCase {
    private let currentCharacter = GlobalKeybindPreferences.currentCharacter
    // Not the app's own, which the installed copy uses too. Created in setUp so
    // filtered tests never allocate an orphaned suite.
    private var ownDefaults: TestDefaults!

    override func setUp() {
        super.setUp()
        ownDefaults = TestDefaults("GlobalShortcut")
        Preferences.store = ownDefaults.defaults
        GlobalKeybindPreferences.currentCharacter = { _ in nil }
    }

    override func tearDown() {
        GlobalKeybindPreferences.currentCharacter = currentCharacter
        Preferences.store = Preferences.ownStore
        ownDefaults?.remove()
        ownDefaults = nil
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
        Preferences.globalKey = shortcut(flags: 1 << 8)
        let model = GeneralSettingsModel()
        model.refreshShortcutTitles()
        XCTAssertEqual(model.shortcutTitle, "A")
        GlobalKeybindPreferences.currentCharacter = { _ in "q" }
        model.refreshShortcutTitles()
        XCTAssertEqual(model.shortcutTitle, "Q")
    }

    // Keeps observers to itself; the real one would reach every app.
    private final class RecordingCenter: DistributedNotificationCenter, @unchecked Sendable {
        var observed: [(observer: AnyObject, selector: Selector, name: Notification.Name?, behavior: SuspensionBehavior)] = []
        override func addObserver(_ observer: Any, selector: Selector, name: NSNotification.Name?, object: String?,
                                  suspensionBehavior: SuspensionBehavior) {
            observed.append((observer as AnyObject, selector, name, suspensionBehavior))
        }
        var removals = 0
        override func removeObserver(_ observer: Any) {
            removals += 1
        }
    }

    func testAnotherKeyboardLayoutRefreshesTheTitles() throws {
        let previousCenter = PreferencesViewController.keyboardLayoutCenter
        defer { PreferencesViewController.keyboardLayoutCenter = previousCenter }
        let center = RecordingCenter()
        PreferencesViewController.keyboardLayoutCenter = center
        Preferences.globalKey = shortcut(flags: 1 << 8)
        let settings = PreferencesViewController.initWithStoryboard()
        _ = settings.view
        let observed = try XCTUnwrap(center.observed.first)
        XCTAssertEqual(center.observed.count, 1)
        XCTAssertEqual(observed.name?.rawValue, kTISNotifySelectedKeyboardInputSourceChanged as String)
        XCTAssertEqual(observed.behavior, .deliverImmediately, "Tuckaway is rarely in front")
        let model = try XCTUnwrap(observed.observer as? GeneralSettingsModel)
        XCTAssertEqual(model.shortcutTitle, "A")
        GlobalKeybindPreferences.currentCharacter = { _ in "q" }
        // A center of this test's own to deliver it.
        let local = NotificationCenter()
        local.addObserver(model, selector: observed.selector, name: observed.name, object: nil)
        local.post(name: try XCTUnwrap(observed.name), object: nil)
        XCTAssertEqual(model.shortcutTitle, "Q")
    }

    // Coming back from System Settings, where what it found was fixed.
    func testTheSetupCheckRunsAgainWhenTuckawayIsBackInFront() throws {
        let previous = PreferencesViewController.keyboardLayoutCenter
        defer { PreferencesViewController.keyboardLayoutCenter = previous }
        let center = RecordingCenter()
        PreferencesViewController.keyboardLayoutCenter = center
        let settings = PreferencesViewController.initWithStoryboard()
        _ = settings.view
        let model = try XCTUnwrap(center.observed.first?.observer as? GeneralSettingsModel)
        var checks = 0
        let subscription = model.$setupIssues.dropFirst().sink { _ in checks += 1 }
        defer { subscription.cancel() }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(checks, 0, "not before the user ran it")
        model.runSetupCheck()
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(checks, 2)
    }

    // One without a view, which AppKit would keep until later.
    func testClosingSettingsStopsWatchingTheKeyboard() {
        let previous = PreferencesViewController.keyboardLayoutCenter
        defer { PreferencesViewController.keyboardLayoutCenter = previous }
        let center = RecordingCenter()
        PreferencesViewController.keyboardLayoutCenter = center
        autoreleasepool { _ = PreferencesViewController() }
        XCTAssertEqual(center.removals, 1)
    }

    func testTheSetupCheckSaysWhatChanged() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let model = GeneralSettingsModel()
        var isAccessibilityGranted = false, layoutIsReadable = true
        model.setupInputs = {
            SetupCheck.Inputs(hidingUnavailable: false, runsNativeHiding: true, isAccessibilityGranted: isAccessibilityGranted,
                              usesSeparateBar: false, isScreenRecordingGranted: true, hiddenIconCount: 1, layoutIsReadable: layoutIsReadable,
                              isArrowOnScreen: true)
        }
        model.recheckSetup()
        model.runSetupCheck()
        XCTAssertEqual(model.setupIssues, [.missingAccessibility])
        model.recheckSetup()
        XCTAssertEqual(said, [], "nothing changed")
        isAccessibilityGranted = true
        model.recheckSetup()
        XCTAssertEqual(said, ["Everything looks right.".localized])
        model.recheckSetup()
        XCTAssertEqual(said.count, 1)
        isAccessibilityGranted = false
        model.isShown = false
        model.recheckSetup()
        XCTAssertEqual(said.count, 1, "Settings is closed")
        model.isShown = true
        isAccessibilityGranted = true
        layoutIsReadable = false
        model.recheckSetup()
        XCTAssertEqual(said.count, 1, "the icons aren't read yet")
        layoutIsReadable = true
        model.recheckSetup()
        XCTAssertEqual(said.count, 1, "nothing changed since it was last said")
        isAccessibilityGranted = false
        model.recheckSetup()
        XCTAssertEqual(said.count, 2)
        isAccessibilityGranted = true
        layoutIsReadable = false
        model.recheckSetup()
        XCTAssertEqual(said.count, 2)
        layoutIsReadable = true
        model.recheckSetup()
        XCTAssertEqual(said.dropFirst(2), ["Everything looks right.".localized], "now they are")
        // Asked while they aren't, the answer is that, and what they show is news.
        layoutIsReadable = false
        model.runSetupCheck()
        XCTAssertEqual(model.setupIssues, [.layoutUnread])
        model.recheckSetup()
        XCTAssertEqual(said.count, 3)
        layoutIsReadable = true
        model.recheckSetup()
        XCTAssertEqual(said.dropFirst(3), ["Everything looks right.".localized])
    }

    // It said all was well before macOS had placed the new arrow.
    func testRepairIsCheckedOnceTheArrowIsBack() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        for issue in [SetupCheck.Issue.arrowOffScreen, .separatorMisplaced] {
            said = []
            let model = GeneralSettingsModel()
            var isWrong = true, checks: [() -> Void] = []
            model.afterRepair = { checks.append($0) }
            model.setupInputs = {
                var inputs = SetupCheck.Inputs(hidingUnavailable: false, runsNativeHiding: false, isAccessibilityGranted: true,
                                               usesSeparateBar: false, isScreenRecordingGranted: true, hiddenIconCount: 0,
                                               layoutIsReadable: nil, isArrowOnScreen: !(isWrong && issue == .arrowOffScreen))
                inputs.isSeparatorMisplaced = isWrong && issue == .separatorMisplaced
                return inputs
            }
            model.runSetupCheck()
            XCTAssertEqual(model.setupIssues, [issue])
            isWrong = false
            model.fix(issue)
            XCTAssertEqual(model.setupIssues, [issue], "not yet")
            XCTAssertEqual(said, [])
            XCTAssertEqual(checks.count, 1)
            checks.forEach { $0() }
            XCTAssertEqual(model.setupIssues, [])
            XCTAssertEqual(said, ["Everything looks right.".localized])
        }
    }

    // It stopped listening without a word.
    func testAKeyThatCantBeAShortcutBeeps() throws {
        let beep = PreferencesViewController.beep
        defer { PreferencesViewController.beep = beep }
        var beeps = 0
        PreferencesViewController.beep = { beeps += 1 }
        let settings = PreferencesViewController.initWithStoryboard()
        _ = settings.view
        settings.updateGlobalShortcut(try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)))
        XCTAssertEqual(beeps, 1)
    }

    // Not with macOS, which would take the keys from whoever runs the tests.
    private func recordRegistered(_ body: () throws -> Void) rethrows -> [[UInt32]] {
        let register = AppDelegate.register
        defer { AppDelegate.register = register }
        var registered: [[UInt32]] = [], shortcuts: [UnregisteredShortcut] = []
        AppDelegate.register = {
            registered.append([$0.carbonKeyCode, $0.carbonModifiers])
            shortcuts.append(UnregisteredShortcut())
            return shortcuts[shortcuts.count - 1]
        }
        try body()
        XCTAssertFalse(shortcuts.contains { $0.keyDownHandler == nil }, "takes the keys but does nothing")
        return registered
    }

    func testSavedShortcutsAreRegisteredAtLaunch() {
        Preferences.globalKey = shortcut(keyCode: 4, flags: 1 << 8)
        Preferences.presentationModeKey = shortcut(keyCode: 5, flags: 1 << 11)
        Preferences.findHiddenIconKey = shortcut(keyCode: 6, flags: 1 << 12)
        UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles = MenuBarProfiles(profiles: ["Work": ["a"]])
        Preferences.profileShortcuts = ["Work": shortcut(keyCode: 38, flags: 1 << 8), "Deleted": shortcut(keyCode: 40, flags: 1 << 8)]
        let registered = recordRegistered { AppDelegate().setupHotKey() }
        XCTAssertEqual(registered, StatusBarController.supportsPresentationMode
                       ? [[4, 1 << 8], [5, 1 << 11], [6, 1 << 12], [38, 1 << 8]] : [[4, 1 << 8]])
    }

    func testARecordedShortcutIsSavedAndRegistered() throws {
        let appDelegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        defer { appDelegate.hotKey = nil }
        let registered = try recordRegistered {
            PreferencesViewController().updateGlobalShortcut(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: 0, context: nil,
                characters: "h", charactersIgnoringModifiers: "h", isARepeat: false, keyCode: 4)))
        }
        XCTAssertEqual(registered, [[4, (1 << 8) | (1 << 11)]])
        XCTAssertEqual(Preferences.globalKey?.keyCode, 4)
        XCTAssertNotNil(appDelegate.hotKey?.keyDownHandler)
    }

    func testASavedShortcutIsShownAndSaid() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let model = GeneralSettingsModel()
        for (kind, title) in [(ShortcutKind.toggle, \GeneralSettingsModel.shortcutTitle),
                              (.presentation, \.presentationShortcutTitle), (.find, \.findShortcutTitle)] {
            model.recordingKind = kind
            model.didRecord(shortcut(keyCode: 79))
            XCTAssertEqual(model[keyPath: title], "F18")
        }
        XCTAssertEqual(said, ["F18", "F18", "F18"])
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
        XCTAssertEqual(shortcut(function: true).description, "A", "the registered shortcut has no Fn, and fires without it")
        XCTAssertEqual(shortcut(keyCode: 79, function: true).description, "F18")
    }

    func testInvalidSavedShortcutIsIgnored() {
        Preferences.globalKey = shortcut(flags: 1 << 9)
        XCTAssertNil(Preferences.globalKey)
    }

    func testInvalidRecordingPreservesSavedShortcut() {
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
        let commandJ = shortcut(keyCode: 38, flags: 1 << 8)

        Preferences.profileShortcuts = ["Work": commandJ, "Typing": shortcut(flags: 1 << 9)]

        XCTAssertEqual(Array(Preferences.profileShortcuts.keys), ["Work"])
        XCTAssertTrue(Preferences.profileShortcuts["Work"]?.isSameCombo(as: commandJ) == true)
    }
}

final class RestartAppsTests: XCTestCase {
    // A late failure of the first restart, during the second.
    func testOnlyTheRestartGoingOnHoldsTheButton() {
        let present = GeneralSettingsModel.presentAlert
        defer { GeneralSettingsModel.presentAlert = present }
        var details: [String] = []
        GeneralSettingsModel.presentAlert = { details.append($1) }
        func app(_ id: String) -> RestartableApp {
            RestartableApp(name: id, bundleIdentifier: id, bundleURL: URL(fileURLWithPath: "/nowhere"), processIdentifiers: [])
        }
        var running: Set<String> = ["a", "b"], pending: [() -> Void] = [], clock: TimeInterval = 0, delay: TimeInterval = 0
        let model = GeneralSettingsModel()
        model.makeRestarter = {
            MenuBarAppRestarter(terminate: { _ in }, isRunning: { running.contains($0.bundleIdentifier) },
                                open: { $1($0.bundleIdentifier != "a") }, after: { delay = $0; pending.append($1) }, now: { clock })
        }
        func tick() {
            let work = pending
            pending = []
            clock += delay
            work.forEach { $0() }
        }
        model.restart([app("a")])
        XCTAssertTrue(model.isRestartingApps)
        for _ in 0..<40 { tick() }
        XCTAssertFalse(model.isRestartingApps)
        XCTAssertEqual(details, [GeneralSettingsModel.explain(.init(stillOpen: [app("a")]))])

        model.restart([app("b")])
        running = ["b"]
        for _ in 0..<5 { tick() }
        XCTAssertEqual(details.last, String(format: "Couldn’t reopen: %@.".localized, "a"))
        XCTAssertTrue(model.isRestartingApps, "still waiting for b")
        running = []
        tick()
        XCTAssertFalse(model.isRestartingApps)
        XCTAssertEqual(details.count, 2)
        XCTAssertNil(GeneralSettingsModel.explain(.init()))
    }

    // It said no app has icons, when it wasn't allowed to look.
    func testRestartingAppsAsksForTheAccessItNeeds() {
        let present = GeneralSettingsModel.presentAlert
        defer { GeneralSettingsModel.presentAlert = present }
        GeneralSettingsModel.presentAlert = { message, _ in XCTFail(message) }
        let model = GeneralSettingsModel()
        var isGranted = false, requests = 0, reads = 0
        model.isAccessibilityGranted = { isGranted }
        model.requestAccessibility = { requests += 1 }
        model.readIcons = { _ in reads += 1 }
        model.restartMenuBarApps()
        XCTAssertEqual([requests, reads], [1, 0])
        XCTAssertFalse(model.isRestartingApps)
        isGranted = true
        model.restartMenuBarApps()
        XCTAssertEqual([requests, reads], [1, 1])
        XCTAssertTrue(model.isRestartingApps)
    }

    func testReclickingActiveShortcutCancelsRecording() {
        let settings = PreferencesViewController.initWithStoryboard()
        _ = settings.view
        settings.register(.toggle)
        XCTAssertTrue(settings.listening)
        XCTAssertEqual(settings.modelForTesting.recordingKind, .toggle)
        settings.register(.toggle)
        XCTAssertFalse(settings.listening)
        settings.register(.toggle)
        settings.register(.find)
        XCTAssertTrue(settings.listening)
        XCTAssertEqual(settings.modelForTesting.recordingKind, .find)
        settings.cancelShortcutRecording()
    }

    // Saving a new schedule did nothing unless a box was ticked first.
    func testANewScheduleIsSavedAsShown() throws {
        let new = GeneralSettingsModel.ScheduleEditor(nil)
        XCTAssertTrue(new.from.isEnabled)
        XCTAssertTrue(new.to.isEnabled)
        XCTAssertGreaterThanOrEqual(new.view.frame.width, new.view.fittingSize.width)
        XCTAssertGreaterThanOrEqual(new.view.frame.height, new.view.fittingSize.height)
        XCTAssertEqual(new.choice, .some(ProfileSchedule.edited(start: 9 * 60, end: 17 * 60)))
        new.enabled.state = .off
        new.syncEnabledState()
        XCTAssertFalse(new.from.isEnabled)
        XCTAssertFalse(new.to.isEnabled)
        XCTAssertEqual(new.choice, .some(nil))
        new.enabled.state = .on
        new.syncEnabledState()
        XCTAssertTrue(new.from.isEnabled)
        XCTAssertTrue(new.to.isEnabled)
        let current = try XCTUnwrap(ProfileSchedule.edited(start: 22 * 60, end: 7 * 60))
        let editor = GeneralSettingsModel.ScheduleEditor(current)
        XCTAssertEqual(editor.choice, .some(current))
        editor.to.dateValue = editor.from.dateValue
        if case .some = editor.choice { XCTFail("never starts") }
        editor.enabled.state = .off
        XCTAssertEqual(editor.choice, .some(nil), "removes it, whatever the times")
    }

    func testScheduleEditorViewKeepsTargetAliveWithoutRetainCycleAndLinksLabels() {
        weak var weakEditor: GeneralSettingsModel.ScheduleEditor?
        let (view, enabled, from, to): (NSView, NSButton, NSDatePicker, NSDatePicker) = autoreleasepool {
            let editor = GeneralSettingsModel.ScheduleEditor(nil)
            weakEditor = editor
            return (editor.view, editor.enabled, editor.from, editor.to)
        }
        XCTAssertNil(weakEditor, "ScheduleEditor must not retain-cycle through its view")
        XCTAssertTrue(enabled.target === view)
        XCTAssertNotNil(from.accessibilityTitleUIElement())
        XCTAssertNotNil(to.accessibilityTitleUIElement())

        enabled.state = .off
        enabled.sendAction(enabled.action, to: enabled.target)
        XCTAssertFalse(from.isEnabled)
        XCTAssertFalse(to.isEnabled)
        enabled.state = .on
        enabled.sendAction(enabled.action, to: enabled.target)
        XCTAssertTrue(from.isEnabled)
        XCTAssertTrue(to.isEnabled)
    }

    func testTwoRestartsOfOneAppOpenItOnce() {
        let present = GeneralSettingsModel.presentAlert
        defer { GeneralSettingsModel.presentAlert = present }
        GeneralSettingsModel.presentAlert = { _, _ in }
        let app = RestartableApp(name: "a", bundleIdentifier: "a", bundleURL: URL(fileURLWithPath: "/nowhere"), processIdentifiers: [])
        var isRunning = true, opened = 0, pending: [() -> Void] = [], clock: TimeInterval = 0, delay: TimeInterval = 0
        let model = GeneralSettingsModel()
        model.makeRestarter = {
            MenuBarAppRestarter(terminate: { _ in }, isRunning: { _ in isRunning },
                                open: { opened += 1; $1(true) }, after: { delay = $0; pending.append($1) }, now: { clock })
        }
        model.restart([app])
        for _ in 0..<45 {
            let work = pending
            pending = []
            clock += delay
            work.forEach { $0() }
        }
        model.restart([app])
        isRunning = false
        while !pending.isEmpty { pending.removeFirst()() }
        XCTAssertEqual(opened, 1)
    }
}
