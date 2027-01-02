import XCTest
@testable import Tuckaway

// Settings opens on the first launch so a new user can find the app, and on
// later launches (logins, update relaunches) only when asked to.
final class LaunchPreferencesTests: XCTestCase {
    func testATestWithoutAStoreOfItsOwnCantChangeTheRealSettings() throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.brunoalumn.tuckaway")
        XCTAssertTrue(Preferences.store === Preferences.ownStore, "a test left its store behind")
        let key = "test.\(UUID().uuidString)"
        let hostSuite = "TuckawayUnitTests.Host.\(getpid())"
        Preferences.store.set(1, forKey: key)
        defer {
            Preferences.store.removeObject(forKey: key)
            Preferences.store.removePersistentDomain(forName: hostSuite)
        }
        Preferences.store.synchronize()
        XCTAssertNil(CFPreferencesCopyAppValue(key as CFString, "com.brunoalumn.tuckaway" as CFString))
        XCTAssertTrue(try SettingsFile(hostSuite).keys().contains(key))
    }

    // It opens the menu bar for a moment when an app that can have an icon starts,
    // and quits if it finds another copy of itself.
    func testAnInstalledCopyIgnoresTheAppThatRunsTheTests() {
        XCTAssertEqual(NSRunningApplication.current.activationPolicy, .prohibited)
        LiveInput.setAccessoryActivationPolicy(activate: true)
        XCTAssertEqual(NSRunningApplication.current.activationPolicy, .prohibited)
        XCTAssertFalse(AppDelegate.otherCopies(than: 0).contains { $0.processIdentifier == getpid() })
    }

    // macOS has no rule against this, so the code has to leave it.
    func testTheDevelopersInputIsNotWatched() {
        XCTAssertNil(LiveInput.addGlobalMonitor(for: .mouseMoved) { _ in })
        XCTAssertNil(LiveInput.addLocalMonitor(for: .mouseMoved) { $0 })
        let observer = ClickObserver(.leftMouseDown) {}
        defer { observer.stop() }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: 64), count: UInt32 = 0
        XCTAssertEqual(CGGetEventTapList(64, &taps, &count), .success)
        XCTAssertFalse(taps.prefix(Int(count)).contains { $0.tappingProcess == getpid() })
    }

    // AppKit saves where they are by itself, in the app's own settings. macOS
    // refuses writing that domain and its file (TestIsolationTests proves refused
    // writes never reach disk), and child processes can't read the real file either.
    func testMenuBarItemsInTestsLeaveNothingInTheRealSettings() {
        let name = "test.\(UUID().uuidString)", bar = NSStatusBar()
        let item = bar.statusItem(withLength: 20)
        item.autosaveName = name
        item.isVisible = false
        item.isVisible = true
        bar.removeStatusItem(item)
        let realPath = SettingsFile("com.brunoalumn.tuckaway").url.path
        let writeFD = open(realPath, O_WRONLY | O_CREAT, 0o600)
        let writeErrno = errno
        if writeFD >= 0 { close(writeFD) }
        XCTAssertEqual(writeFD, -1)
        XCTAssertEqual(writeErrno, EPERM)
    }

    func testSettingsOpenOnTheFirstLaunchOnly() {
        XCTAssertTrue(AppDelegate.opensPreferencesOnLaunch(isFirstLaunch: true, showPreferencesOnLaunch: false))
        XCTAssertFalse(AppDelegate.opensPreferencesOnLaunch(isFirstLaunch: false, showPreferencesOnLaunch: false))
    }

    func testTheSettingStillOpensThemEveryLaunch() {
        XCTAssertTrue(AppDelegate.opensPreferencesOnLaunch(isFirstLaunch: false, showPreferencesOnLaunch: true))
    }

    func testShowingSettingsOnEveryLaunchIsOffByDefault() {
        XCTAssertEqual(AppDelegate.defaultPreferenceValues[UserDefaults.Key.isShowPreference] as? Bool, false)
    }

    func testPopoverPanelsCanBecomeKeyAndExposeAccessibility() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let arrow = CGRect(x: screen.frame.maxX - 100, y: screen.frame.maxY - 24, width: 24, height: 24)

        let prompt = NewMenuBarAppPromptController()
        prompt.present = { _ in }
        XCTAssertTrue(prompt.panelForTesting.canBecomeKey)
        XCTAssertTrue(prompt.panelForTesting.autorecalculatesKeyViewLoop)
        XCTAssertEqual(prompt.panelForTesting.accessibilityRole(), .popover)
        XCTAssertFalse((prompt.panelForTesting.accessibilityLabel() ?? "").isEmpty)
        XCTAssertTrue(prompt.panelForTesting.contentView is PopoverPanelBackgroundView)

        var promptAnswer: Bool?
        prompt.show(bundleIdentifier: "com.example.newapp", below: arrow, on: screen) { promptAnswer = $0 }
        prompt.panelForTesting.cancelOperation(nil)
        XCTAssertEqual(promptAnswer, false)

        let notice = ArrowLostNoticeController()
        notice.present = { _ in }
        XCTAssertTrue(notice.panelForTesting.canBecomeKey)
        XCTAssertTrue(notice.panelForTesting.autorecalculatesKeyViewLoop)
        XCTAssertEqual(notice.panelForTesting.accessibilityRole(), .popover)
        XCTAssertFalse((notice.panelForTesting.accessibilityLabel() ?? "").isEmpty)
        XCTAssertTrue(notice.panelForTesting.contentView is PopoverPanelBackgroundView)

        var dismissed = false
        notice.show(below: arrow, on: screen, actions: .init(
            repair: {}, openSettings: {}, quit: {}, notNow: { dismissed = true }))
        notice.panelForTesting.cancelOperation(nil)
        XCTAssertTrue(dismissed)

        let search = HiddenIconSearchController()
        search.present = { _ in }
        XCTAssertTrue(search.panelForTesting.canBecomeKey)
        XCTAssertTrue(search.panelForTesting.autorecalculatesKeyViewLoop)
        XCTAssertEqual(search.panelForTesting.accessibilityRole(), .popover)
        XCTAssertFalse((search.panelForTesting.accessibilityLabel() ?? "").isEmpty)
        XCTAssertTrue(search.panelForTesting.contentView is PopoverPanelBackgroundView)
        XCTAssertTrue(search.panelForTesting.initialFirstResponder === search.searchFieldForTesting)
        XCTAssertEqual(search.searchFieldForTesting.accessibilityLabel(), "Search hidden icons".localized)

        // Row icons must not mutate the caller's NSImage size, and clearing via action re-filters.
        let icon = NSImage(size: NSSize(width: 64, height: 64))
        search.show(entries: [
            .init(name: "AlphaApp", icon: icon, frame: CGRect(x: 10, y: 0, width: 22, height: 24)),
            .init(name: "BetaApp", icon: nil, frame: CGRect(x: 40, y: 0, width: 22, height: 24)),
        ], below: arrow, on: screen) { _ in }
        XCTAssertEqual(icon.size, NSSize(width: 64, height: 64))
        XCTAssertEqual(search.rowButtonsForTesting.count, 2)
        XCTAssertEqual(search.rowButtonsForTesting.first?.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(search.rowButtonsForTesting.first?.toolTip, "AlphaApp")
        search.searchFieldForTesting.stringValue = "Beta"
        search.searchFieldForTesting.sendAction(search.searchFieldForTesting.action, to: search.searchFieldForTesting.target)
        XCTAssertEqual(search.rowButtonsForTesting.count, 1)
        search.searchFieldForTesting.stringValue = ""
        search.searchFieldForTesting.sendAction(search.searchFieldForTesting.action, to: search.searchFieldForTesting.target)
        XCTAssertEqual(search.rowButtonsForTesting.count, 2)

        let separateBar = HiddenItemsBarPanelController()
        XCTAssertEqual(separateBar.panelForTesting.accessibilityRole(), .popover)
        XCTAssertEqual(separateBar.panelForTesting.accessibilityLabel(), "Hidden icons".localized)
        let darkView = HiddenItemsBarView(frame: NSRect(x: 0, y: 0, width: 120, height: 30))
        darkView.prefersDarkBackground = true
        XCTAssertEqual(darkView.borderStrokeColor.alphaComponent, 0.28, accuracy: 0.01)
        darkView.prefersDarkBackground = false
        XCTAssertEqual(darkView.borderStrokeColor, .separatorColor)
    }

    func testMenuBarItemManagerDropLabelKeyboardAndVoiceOver() {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        for label in manager.emptyLabels.values {
            XCTAssertNil(label.hitTest(NSPoint(x: 1, y: 1)), "Drop items here must not block drags")
            XCTAssertEqual(label.textColor, .secondaryLabelColor)
        }
        XCTAssertEqual(manager.refreshButton.keyEquivalent, "r")
        XCTAssertEqual(manager.refreshButton.keyEquivalentModifierMask, .command)
        XCTAssertEqual(manager.refreshButton.accessibilityLabel(), "Refresh".localized)
        for label in manager.countLabels.values {
            XCTAssertFalse(label.isAccessibilityElement())
        }
        manager.apply(found: [], accessibilityTrusted: false)
        XCTAssertEqual(manager.permissionButton.keyEquivalent, "\r")
        let sample = ManagedMenuBarItem(id: "com.example.a", element: AXUIElementCreateSystemWide(),
                                        bundleIdentifier: "com.example.a", appName: "Example", title: "",
                                        icon: nil, position: CGPoint(x: 100, y: 0), size: CGSize(width: 22, height: 24),
                                        section: .visible)
        manager.apply(found: [sample], accessibilityTrusted: true)
        XCTAssertEqual(manager.permissionButton.keyEquivalent, "")
    }

    func testSettingsWindowRecalculatesKeyViewLoop() throws {
        let storyboard = NSStoryboard(name: "Main", bundle: Bundle(for: PreferencesWindowController.self))
        let controller = try XCTUnwrap(storyboard.instantiateController(withIdentifier: "MainWindow") as? PreferencesWindowController)
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.autorecalculatesKeyViewLoop)
    }

    func testHiddenIconSearchSyncsSelectionOnFocusedRowArrowsAndAvoidsTintMutationInUpdateLayer() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let arrow = CGRect(x: screen.frame.maxX - 100, y: screen.frame.maxY - 24, width: 24, height: 24)
        let search = HiddenIconSearchController()
        search.present = { _ in }
        var picked: [String] = []
        search.show(entries: ["A", "B", "C", "D"].enumerated().map { index, name in
            .init(name: name, icon: nil, frame: CGRect(x: CGFloat(index * 30), y: 0, width: 22, height: 24))
        }, below: arrow, on: screen) { picked.append($0.name) }

        let rows = search.rowButtonsForTesting
        XCTAssertEqual(rows.count, 4)
        XCTAssertTrue(search.panelForTesting.makeFirstResponder(rows[2]))
        XCTAssertEqual(search.selectedIndexForTesting, 2)

        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "", charactersIgnoringModifiers: "",
                                                  isARepeat: false, keyCode: 125))
        let up = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: 0, windowNumber: 0, context: nil,
                                                characters: "", charactersIgnoringModifiers: "",
                                                isARepeat: false, keyCode: 126))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                   timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: "\r", charactersIgnoringModifiers: "\r",
                                                   isARepeat: false, keyCode: 36))

        rows[2].keyDown(with: down)
        XCTAssertEqual(search.selectedIndexForTesting, 3)
        search.rowButtonsForTesting[3].keyDown(with: enter)
        XCTAssertEqual(picked, ["D"])

        // Re-show and move upward from row 3 -> row 2.
        search.show(entries: ["A", "B", "C", "D"].enumerated().map { index, name in
            .init(name: name, icon: nil, frame: CGRect(x: CGFloat(index * 30), y: 0, width: 22, height: 24))
        }, below: arrow, on: screen) { picked.append($0.name) }
        XCTAssertTrue(search.panelForTesting.makeFirstResponder(search.rowButtonsForTesting[3]))
        search.rowButtonsForTesting[3].keyDown(with: up)
        XCTAssertEqual(search.selectedIndexForTesting, 2)
        search.rowButtonsForTesting[2].keyDown(with: enter)
        XCTAssertEqual(picked, ["D", "C"])

        // Calling updateLayer() directly must not clobber contentTintColor.
        let button = try XCTUnwrap(search.rowButtonsForTesting.first)
        button.contentTintColor = .systemRed
        button.updateLayer()
        XCTAssertEqual(button.contentTintColor, .systemRed)
    }

    func testPreferencesWindowCommandShortcutsHandleCapsLockShiftWAndTabs() throws {
        let storyboard = NSStoryboard(name: "Main", bundle: Bundle(for: PreferencesWindowController.self))
        let controller = try XCTUnwrap(storyboard.instantiateController(withIdentifier: "MainWindow") as? PreferencesWindowController)
        _ = try XCTUnwrap(controller.window)
        let tabs = try XCTUnwrap(controller.contentViewController as? NSTabViewController)

        func key(_ chars: String, mods: NSEvent.ModifierFlags, code: UInt16 = 0) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                                           timestamp: 0, windowNumber: 0, context: nil,
                                           characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: code))
        }

        XCTAssertTrue(controller.performKeyEquivalent(with: try key("2", mods: .command)))
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 1)
        XCTAssertTrue(controller.performKeyEquivalent(with: try key("1", mods: [.command, .capsLock])))
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 0)
        if tabs.tabViewItems.count >= 3 {
            XCTAssertTrue(controller.performKeyEquivalent(with: try key("3", mods: .command)))
            XCTAssertEqual(tabs.selectedTabViewItemIndex, 2)
        }
        // On a French keyboard.
        XCTAssertTrue(controller.performKeyEquivalent(with: try key("&", mods: .command, code: 18)))
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 0)
        if tabs.tabViewItems.count >= 3 {
            XCTAssertTrue(controller.performKeyEquivalent(with: try key("\"", mods: .command, code: 20)))
            XCTAssertEqual(tabs.selectedTabViewItemIndex, 2)
        }
        XCTAssertTrue(controller.performKeyEquivalent(with: try key("é", mods: .command, code: 19)))
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 1)
        final class ClosingWindow: NSWindow {
            var closes = 0
            override func performClose(_ sender: Any?) { closes += 1 }
        }
        let window = ClosingWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        // Menu Bar Items ends its session when it leaves a window, which needs the status bar.
        tabs.selectedTabViewItemIndex = 0
        controller.window = window
        XCTAssertTrue(controller.performKeyEquivalent(with: try key("W", mods: [.command, .shift])))
        XCTAssertTrue(controller.performKeyEquivalent(with: try key("w", mods: [.command, .capsLock])))
        XCTAssertEqual(window.closes, 2)
    }

    func testWindowBringToFrontDeminiaturizesBeforeOrderingFront() {
        final class RecordingWindow: NSWindow {
            var fakeMiniaturized = false
            var events: [String] = []
            override var isMiniaturized: Bool { fakeMiniaturized }
            override func deminiaturize(_ sender: Any?) { events.append("deminiaturize") }
            override func makeKeyAndOrderFront(_ sender: Any?) { events.append("orderFront") }
        }

        let window = RecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                     styleMask: [.titled], backing: .buffered, defer: true)
        window.fakeMiniaturized = true
        window.bringToFront()
        XCTAssertEqual(window.events, ["deminiaturize", "orderFront"])

        window.events = []
        window.fakeMiniaturized = false
        window.bringToFront()
        XCTAssertEqual(window.events, ["orderFront"])
    }
}
