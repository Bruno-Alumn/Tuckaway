//
//  AutoStartTests.swift
//  HiddenBarTests
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import ServiceManagement
import XCTest

private final class FakeLoginItem: LoginItemServing {
    struct StubbedError: Error {}

    var status: SMAppService.Status
    var error: Error?
    private(set) var registerCalls = 0
    private(set) var unregisterCalls = 0

    init(status: SMAppService.Status) {
        self.status = status
    }

    func register() throws {
        registerCalls += 1
        if let error { throw error }
    }

    func unregister() throws {
        unregisterCalls += 1
        if let error { throw error }
    }
}

final class AutoStartTests: XCTestCase {

    func testOnlyAnInstalledReleaseBuildMayRegister() {
        let installed = URL(fileURLWithPath: "/Applications/Tuckaway.app")
        let inUserFolder = URL(fileURLWithPath: "/Users/someone/Applications/Tuckaway.app")
        let built = URL(fileURLWithPath: "/Users/someone/Tuckaway/build/DerivedData/Build/Products/Release-Direct/Tuckaway.app")
        XCTAssertTrue(AutoStart.mayRegister(bundleURL: installed, isDebugBuild: false))
        XCTAssertTrue(AutoStart.mayRegister(bundleURL: inUserFolder, isDebugBuild: false))
        XCTAssertFalse(AutoStart.mayRegister(bundleURL: built, isDebugBuild: false))
        XCTAssertFalse(AutoStart.mayRegister(bundleURL: installed, isDebugBuild: true))
    }

    // What macOS answers for an app it has never registered.
    func testTurningOffAnAppMacOSNeverRegisteredWorks() {
        let service = FakeLoginItem(status: .notFound)
        XCTAssertTrue(AutoStart.apply(enabled: false, service: service))
        XCTAssertEqual(service.unregisterCalls, 0)
        XCTAssertFalse(AutoStart.apply(enabled: true, service: service))
    }

    func testOnlyAnItemTheUserSwitchedOffCountsAsTurnedOff() {
        XCTAssertTrue(AutoStart.isTurnedOffByUser(service: FakeLoginItem(status: .requiresApproval)))
        for status in [SMAppService.Status.enabled, .notRegistered, .notFound] {
            XCTAssertFalse(AutoStart.isTurnedOffByUser(service: FakeLoginItem(status: status)))
        }
    }

    func testEnableCallsRegisterWhenNotRegistered() {
        let service = FakeLoginItem(status: .notRegistered)
        _ = AutoStart.apply(enabled: true, service: service)
        XCTAssertEqual(service.registerCalls, 1)
        XCTAssertEqual(service.unregisterCalls, 0)
    }

    func testEnableSucceedsWhenRegistrationLandsEnabled() {
        let service = TransitioningLoginItem(finalStatus: .enabled)
        XCTAssertTrue(AutoStart.apply(enabled: true, service: service))
    }

    func testEnableIsNoOpWhenAlreadyEnabled() {
        let service = FakeLoginItem(status: .enabled)
        XCTAssertTrue(AutoStart.apply(enabled: true, service: service))
        XCTAssertEqual(service.registerCalls, 0)
    }

    func testDisableUnregistersWhenEnabled() {
        let service = TransitioningLoginItem(initialStatus: .enabled, finalStatus: .notRegistered)
        XCTAssertTrue(AutoStart.apply(enabled: false, service: service))
    }

    func testDisableIsNoOpWhenNotRegistered() {
        let service = FakeLoginItem(status: .notRegistered)
        XCTAssertTrue(AutoStart.apply(enabled: false, service: service))
        XCTAssertEqual(service.unregisterCalls, 0)
    }

    func testEnableReportsFailureWhenRegisterThrows() {
        let service = FakeLoginItem(status: .notRegistered)
        service.error = FakeLoginItem.StubbedError()
        XCTAssertFalse(AutoStart.apply(enabled: true, service: service))
    }

    // register() not throwing is not proof of success: a registration that lands
    // on .requiresApproval must still surface as failure so the checkbox reverts.
    func testEnableReportsFailureOnRequiresApproval() {
        let service = TransitioningLoginItem(finalStatus: .requiresApproval)
        XCTAssertFalse(AutoStart.apply(enabled: true, service: service))
    }

    func testDisableReportsFailureWhenUnregisterThrows() {
        let service = FakeLoginItem(status: .enabled)
        service.error = FakeLoginItem.StubbedError()
        XCTAssertFalse(AutoStart.apply(enabled: false, service: service))
    }
}

// A fake whose register/unregister moves status to a given terminal value, like
// the real SMAppService does on success.
private final class TransitioningLoginItem: LoginItemServing {
    var status: SMAppService.Status
    private let finalStatus: SMAppService.Status

    init(initialStatus: SMAppService.Status = .notRegistered, finalStatus: SMAppService.Status) {
        self.status = initialStatus
        self.finalStatus = finalStatus
    }

    func register() throws { status = finalStatus }
    func unregister() throws { status = finalStatus }
}

final class LegacyLoginItemMigrationTests: XCTestCase {
    private var suite: TestDefaults!
    private var defaults: UserDefaults { suite.defaults }

    override func setUp() {
        super.setUp()
        suite = TestDefaults("LegacyLoginItemMigrationTests")
    }

    override func tearDown() {
        suite.remove()
        super.tearDown()
    }

    func testSuccessfulCleanupDisablesHelperAndRecordsMigration() {
        var disabledIdentifier: String?
        let succeeded = LegacyLoginItemMigration.migrate(defaults: defaults) { identifier, enabled in
            disabledIdentifier = identifier as String
            XCTAssertFalse(enabled)
            return true
        }

        XCTAssertTrue(succeeded)
        XCTAssertEqual(disabledIdentifier, "com.dwarvesv.LauncherApplication")
        XCTAssertTrue(defaults.bool(forKey: "smAppServiceMigrated"))
    }

    func testFailedCleanupIsNotRecordedAndCanBeRetried() {
        var attempts = 0
        let succeeded = LegacyLoginItemMigration.migrate(defaults: defaults) { _, _ in
            attempts += 1
            return false
        }

        XCTAssertFalse(succeeded)
        XCTAssertFalse(defaults.bool(forKey: "smAppServiceMigrated"))
        _ = LegacyLoginItemMigration.migrate(defaults: defaults) { _, _ in
            attempts += 1
            return true
        }
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(defaults.bool(forKey: "smAppServiceMigrated"))
    }

    func testCompletedMigrationDoesNotTouchLegacyRegistration() {
        defaults.set(true, forKey: "smAppServiceMigrated")
        var calls = 0
        XCTAssertTrue(LegacyLoginItemMigration.migrate(defaults: defaults) { _, _ in
            calls += 1
            return false
        })
        XCTAssertEqual(calls, 0)
    }
}

final class MenuBarItemSpacingTests: XCTestCase {
    private final class FakeGlobalPreferences: GlobalIntegerPreferences {
        var values: [String: Int] = [:]
        func integer(forKey key: String) -> Int? { values[key] }
        func set(_ value: Int?, forKey key: String) { values[key] = value }
    }

    func testUnsetSpacingIsStandard() {
        XCTAssertEqual(MenuBarItemSpacing.current(in: FakeGlobalPreferences()), .standard)
    }

    func testApplyingALevelWritesSpacingAndHalfAsMuchPadding() {
        let store = FakeGlobalPreferences()
        MenuBarItemSpacing.apply(.tight, to: store)

        XCTAssertEqual(store.values, ["NSStatusItemSpacing": 4, "NSStatusItemSelectionPadding": 2])
        XCTAssertEqual(MenuBarItemSpacing.current(in: store), .tight)
    }

    func testStandardRemovesBothKeys() {
        let store = FakeGlobalPreferences()
        MenuBarItemSpacing.apply(.compact, to: store)
        MenuBarItemSpacing.apply(.standard, to: store)

        XCTAssertTrue(store.values.isEmpty)
    }

    func testAValueSetElsewhereIsCustomAndLeftAlone() {
        let store = FakeGlobalPreferences()
        store.values = ["NSStatusItemSpacing": 6, "NSStatusItemSelectionPadding": 12]

        XCTAssertEqual(MenuBarItemSpacing.current(in: store), .custom)
        MenuBarItemSpacing.apply(.custom, to: store)
        XCTAssertEqual(store.values, ["NSStatusItemSpacing": 6, "NSStatusItemSelectionPadding": 12])
    }
}

final class ClockDateSettingTests: XCTestCase {
    func testOnlyWhenSpaceAllowsWithASeparatorDropsTheDate() {
        XCTAssertTrue(ClockDateSetting.dropsDateWhileCollapsed(showDate: nil, isAnalog: false, hidesWithSeparator: true))
        XCTAssertTrue(ClockDateSetting.dropsDateWhileCollapsed(showDate: 0, isAnalog: false, hidesWithSeparator: true))
        XCTAssertFalse(ClockDateSetting.dropsDateWhileCollapsed(showDate: 1, isAnalog: false, hidesWithSeparator: true))
        XCTAssertFalse(ClockDateSetting.dropsDateWhileCollapsed(showDate: 2, isAnalog: false, hidesWithSeparator: true))
        XCTAssertFalse(ClockDateSetting.dropsDateWhileCollapsed(showDate: 0, isAnalog: true, hidesWithSeparator: true))
        // macOS 27 hides without a separator and keeps the date.
        XCTAssertFalse(ClockDateSetting.dropsDateWhileCollapsed(showDate: 0, isAnalog: false, hidesWithSeparator: false))
    }
}
