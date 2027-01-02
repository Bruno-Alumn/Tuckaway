import XCTest
@testable import Tuckaway

/// Contract: Preferences.notchOverflowEnabled and AppDelegate's default
/// values must give the user an explicit, persistent, discoverable way to
/// turn the notch-overflow feature off — the exact gap the reviewer on #350
/// flagged ("should we have a way to enable/disable this feature
/// manually?") that the original PR never actually wired into any UI.
/// Serves: the Preferences checkbox (PreferencesViewController) and
/// StatusBarController's context menu, which reads this preference fresh
/// every time getContextMenu() builds a new menu for the next presentation
/// (see showContextMenu(from:)) rather than needing a push notification to
/// stay in sync.
/// Behaviors covered (2): fresh-install default is `true`, and setting the
/// preference persists the new value.
/// Mock boundary: a store of its own. `UserDefaults.standard` is the installed
/// copy's too, and two runs at once could leave the wrong value there.
final class NotchOverflowPreferencesTests: XCTestCase {

    private var defaults: TestDefaults!

    override func setUp() {
        super.setUp()
        defaults = TestDefaults("NotchOverflow")
        Preferences.store = defaults.defaults
        defaults.defaults.register(defaults: AppDelegate.defaultPreferenceValues)
    }

    override func tearDown() {
        Preferences.store = Preferences.ownStore
        defaults?.remove()
        defaults = nil
        super.tearDown()
    }

    // Given a fresh install (defaults never registered by the user)
    // When reading the app's declared default preference values
    // Then notchOverflowEnabled defaults to true
    func test_defaultPreferenceValues_notchOverflowEnabledDefaultsToTrue() {
        let defaults = AppDelegate.defaultPreferenceValues

        XCTAssertEqual(defaults[UserDefaults.Key.notchOverflowEnabled] as? Bool, true,
                       "a first-time user should see notch overflow available without opting in")
    }

    // Given the preference is set to false
    // When reading it back
    // Then it reports false (the setter/getter round-trip persists correctly)
    func test_settingPreferenceFalse_persistsAndReadsBackFalse() {
        Preferences.notchOverflowEnabled = false

        XCTAssertFalse(Preferences.notchOverflowEnabled, "the preference must persist the value it was set to")
    }
}

final class HiddenBarPreferenceMigrationTests: XCTestCase {
    private var suite: TestDefaults!
    private var legacy: TestDefaults!
    private var defaults: UserDefaults { suite.defaults }
    private var suiteName: String { suite.suiteName }
    private var legacyDomain: String { legacy.suiteName }

    override func setUp() {
        super.setUp()
        suite = TestDefaults("TuckawayMigrationTests")
        legacy = TestDefaults("TuckawayMigrationTests.legacy")
    }

    override func tearDown() {
        suite.remove()
        legacy.remove()
        super.tearDown()
    }

    func testMigrationCopiesHiddenBarPreferencesOnce() {
        defaults.setPersistentDomain([UserDefaults.Key.isAutoHide: false], forName: legacyDomain)
        Preferences.migrateFromHiddenBar(defaults: defaults, legacyDomain: legacyDomain, currentDomain: suiteName)
        XCTAssertFalse(defaults.bool(forKey: UserDefaults.Key.isAutoHide))

        defaults.set(true, forKey: UserDefaults.Key.isAutoHide)
        Preferences.migrateFromHiddenBar(defaults: defaults, legacyDomain: legacyDomain, currentDomain: suiteName)
        XCTAssertTrue(defaults.bool(forKey: UserDefaults.Key.isAutoHide))
    }

    func testMigrationDoesNotOverwriteExistingTuckawayPreferences() {
        defaults.set(true, forKey: UserDefaults.Key.isAutoHide)
        defaults.setPersistentDomain([UserDefaults.Key.isAutoHide: false], forName: legacyDomain)
        Preferences.migrateFromHiddenBar(defaults: defaults, legacyDomain: legacyDomain, currentDomain: suiteName)
        XCTAssertTrue(defaults.bool(forKey: UserDefaults.Key.isAutoHide))
    }
}
