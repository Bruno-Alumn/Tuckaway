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
}
