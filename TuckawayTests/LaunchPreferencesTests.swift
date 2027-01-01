import XCTest
@testable import Tuckaway

// Settings opens on the first launch so a new user can find the app, and on
// later launches (logins, update relaunches) only when asked to.
final class LaunchPreferencesTests: XCTestCase {
    // The tests share their bundle ID with the installed copy, and so its settings.
    private let realSettings = SettingsFile("com.brunoalumn.tuckaway")

    func testATestWithoutAStoreOfItsOwnCantChangeTheRealSettings() throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.brunoalumn.tuckaway")
        XCTAssertTrue(Preferences.store === Preferences.ownStore, "a test left its store behind")
        let key = "test.\(UUID().uuidString)"
        Preferences.store.set(1, forKey: key)
        defer { Preferences.store.removeObject(forKey: key) }
        Preferences.store.synchronize()
        XCTAssertFalse(try realSettings.keys().contains(key))
        XCTAssertTrue(try SettingsFile("TuckawayUnitTests.Host.\(getpid())").keys().contains(key))
    }

    // It opens the menu bar for a moment when an app that can have an icon starts,
    // and quits if it finds another copy of itself.
    func testAnInstalledCopyIgnoresTheAppThatRunsTheTests() {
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

    // AppKit saves where they are by itself, in the app's own settings.
    func testMenuBarItemsInTestsLeaveNothingInTheRealSettings() throws {
        let name = "test.\(UUID().uuidString)", bar = NSStatusBar()
        let item = bar.statusItem(withLength: 20)
        item.autosaveName = name
        item.isVisible = false
        item.isVisible = true
        bar.removeStatusItem(item)
        XCTAssertEqual(try realSettings.keys().filter { $0.contains(name) }, [])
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
}
