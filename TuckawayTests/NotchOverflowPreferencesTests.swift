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

    func testExpandIconStyleFallsBackToLegacyTransparentFlagAndOverridesIt() {
        XCTAssertEqual(Preferences.expandIconStyle, .standard)

        Preferences.useTransparentExpandIconEnabled = true
        XCTAssertEqual(Preferences.expandIconStyle, .transparent)

        defaults.defaults.set("sparkles", forKey: UserDefaults.Key.expandIconStyle)
        XCTAssertEqual(Preferences.expandIconStyle, .transparent, "invalid style falls back to legacy flag when enabled")

        Preferences.useTransparentExpandIconEnabled = false
        XCTAssertEqual(Preferences.expandIconStyle, .standard, "invalid style falls back to standard when legacy flag is off")

        Preferences.useTransparentExpandIconEnabled = true
        Preferences.expandIconStyle = .ellipsis
        XCTAssertEqual(Preferences.expandIconStyle, .ellipsis, "explicit ellipsis overrides legacy flag")

        Preferences.expandIconStyle = .standard
        XCTAssertEqual(Preferences.expandIconStyle, .standard, "explicit standard overrides legacy flag")
    }

    func testSpacerCountClampsAndSpacerWidthFallsBackToMedium() {
        XCTAssertEqual(Preferences.spacerCount, 0)
        XCTAssertEqual(Preferences.spacerWidth, .medium)

        let countCases: [(Int, Int)] = [
            (-5, 0),
            (0, 0),
            (3, 3),
            (MenuBarSpacers.maxCount, MenuBarSpacers.maxCount),
            (MenuBarSpacers.maxCount + 10, MenuBarSpacers.maxCount),
        ]
        for (input, expected) in countCases {
            Preferences.spacerCount = input
            XCTAssertEqual(Preferences.spacerCount, expected, "input \(input)")
        }

        for invalidRaw in [-1, 0, 12, 999] {
            defaults.defaults.set(invalidRaw, forKey: UserDefaults.Key.spacerWidth)
            XCTAssertEqual(Preferences.spacerWidth, .medium, "raw \(invalidRaw)")
        }

        for width in MenuBarSpacers.Width.allCases {
            Preferences.spacerWidth = width
            XCTAssertEqual(Preferences.spacerWidth, width)
        }
    }

    func testAutoHideDurationClampsInvalidAndExcessiveValues() {
        let cases: [(Double, Double)] = [
            (0, 10),
            (-3, 10),
            (0.5, 10),
            (1, 1),
            (15, 15),
            (3600, 3600),
            (9999, 3600),
        ]
        for (input, expected) in cases {
            Preferences.numberOfSecondForAutoHide = input
            XCTAssertEqual(Preferences.numberOfSecondForAutoHide, expected, "input \(input)")
        }
    }

    func testPresentationAndFindShortcutsDropInvalidAndClearOnNil() {
        let center = NotificationCenter.default
        var received: [Notification.Name] = []
        let watched: [Notification.Name] = [.prefsChanged, .alwayHideToggle, .transparentExpandIconToggle]
        let tokens = watched.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in
                received.append(name)
            }
        }
        defer { tokens.forEach(center.removeObserver) }

        let invalidShiftOnly = GlobalKeybindPreferences(
            function: false, control: false, command: false, shift: true, option: false, capsLock: false,
            carbonFlags: 1 << 9, characters: "p", keyCode: 35)
        let invalidNoModifiers = GlobalKeybindPreferences(
            function: false, control: false, command: false, shift: false, option: false, capsLock: false,
            carbonFlags: 0, characters: "f", keyCode: 3)
        let validPresentation = GlobalKeybindPreferences(
            function: false, control: false, command: true, shift: false, option: false, capsLock: false,
            carbonFlags: 1 << 8, characters: "p", keyCode: 35)
        let validFind = GlobalKeybindPreferences(
            function: false, control: false, command: false, shift: false, option: true, capsLock: false,
            carbonFlags: 1 << 11, characters: "f", keyCode: 3)

        Preferences.presentationModeKey = invalidShiftOnly
        XCTAssertNil(Preferences.presentationModeKey)
        XCTAssertEqual(received, [.prefsChanged])

        received = []
        Preferences.presentationModeKey = validPresentation
        XCTAssertTrue(Preferences.presentationModeKey?.isSameCombo(as: validPresentation) == true)
        XCTAssertEqual(received, [.prefsChanged])

        received = []
        Preferences.presentationModeKey = nil
        XCTAssertNil(Preferences.presentationModeKey)
        XCTAssertEqual(received, [.prefsChanged])

        received = []
        Preferences.findHiddenIconKey = invalidNoModifiers
        XCTAssertNil(Preferences.findHiddenIconKey)
        XCTAssertEqual(received, [.prefsChanged])

        received = []
        Preferences.findHiddenIconKey = validFind
        XCTAssertTrue(Preferences.findHiddenIconKey?.isSameCombo(as: validFind) == true)
        XCTAssertEqual(received, [.prefsChanged])

        received = []
        Preferences.findHiddenIconKey = nil
        XCTAssertNil(Preferences.findHiddenIconKey)
        XCTAssertEqual(received, [.prefsChanged])

        // Notification contracts for distinct preference groups.
        received = []
        Preferences.alwaysHiddenSectionEnabled = true
        XCTAssertEqual(received, [.alwayHideToggle])

        received = []
        Preferences.expandIconStyle = .ellipsis
        Preferences.useTransparentExpandIconEnabled = true
        XCTAssertEqual(received, [.transparentExpandIconToggle, .transparentExpandIconToggle])

        // Silent keys persist without posting preference notifications.
        received = []
        let checkDate = Date(timeIntervalSince1970: 1_700_000_000)
        Preferences.areSeparatorsHidden = true
        Preferences.notchOverflowEnabled = false
        Preferences.lastUpdateCheck = checkDate
        Preferences.skippedUpdateVersion = "2.5.0"
        XCTAssertEqual(received, [])
        XCTAssertTrue(Preferences.areSeparatorsHidden)
        XCTAssertFalse(Preferences.notchOverflowEnabled)
        XCTAssertEqual(Preferences.lastUpdateCheck, checkDate)
        XCTAssertEqual(Preferences.skippedUpdateVersion, "2.5.0")

        Preferences.lastUpdateCheck = nil
        Preferences.skippedUpdateVersion = nil
        XCTAssertEqual(received, [])
        XCTAssertNil(Preferences.lastUpdateCheck)
        XCTAssertNil(Preferences.skippedUpdateVersion)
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

    func testMigrationPreservesDestinationCopiesMissingLegacyKeysAndIsIdempotent() {
        let destination = TestDefaults("MigrationDestination")
        let source = TestDefaults("MigrationLegacy")
        defer {
            destination.remove()
            source.remove()
        }

        destination.defaults.set(true, forKey: UserDefaults.Key.isAutoHide)
        destination.defaults.set(25.0, forKey: UserDefaults.Key.numberOfSecondForAutoHide)
        source.defaults.setPersistentDomain([
            UserDefaults.Key.isAutoHide: false,
            UserDefaults.Key.numberOfSecondForAutoHide: 5.0,
            UserDefaults.Key.alwaysHiddenSectionEnabled: true,
            UserDefaults.Key.areSeparatorsHidden: true,
        ], forName: source.suiteName)

        Preferences.migrateFromHiddenBar(
            defaults: destination.defaults,
            legacyDomain: source.suiteName,
            currentDomain: destination.suiteName
        )

        XCTAssertTrue(destination.defaults.bool(forKey: UserDefaults.Key.isAutoHide))
        XCTAssertEqual(destination.defaults.double(forKey: UserDefaults.Key.numberOfSecondForAutoHide), 25.0)
        XCTAssertTrue(destination.defaults.bool(forKey: UserDefaults.Key.alwaysHiddenSectionEnabled))
        XCTAssertTrue(destination.defaults.bool(forKey: UserDefaults.Key.areSeparatorsHidden))
        XCTAssertTrue(destination.defaults.bool(forKey: "didMigrateFromHiddenBar"))

        // Repeat migration does not overwrite modified destination values or import later legacy keys.
        destination.defaults.set(false, forKey: UserDefaults.Key.alwaysHiddenSectionEnabled)
        source.defaults.setPersistentDomain([
            UserDefaults.Key.alwaysHiddenSectionEnabled: true,
            UserDefaults.Key.hoverToExpand: true,
        ], forName: source.suiteName)

        Preferences.migrateFromHiddenBar(
            defaults: destination.defaults,
            legacyDomain: source.suiteName,
            currentDomain: destination.suiteName
        )

        XCTAssertFalse(destination.defaults.bool(forKey: UserDefaults.Key.alwaysHiddenSectionEnabled))
        XCTAssertNil(destination.defaults.object(forKey: UserDefaults.Key.hoverToExpand))
    }
}
