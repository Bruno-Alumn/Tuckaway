import XCTest
@testable import Tuckaway

// Export and Import with the panels, the login item and the relaunch replaced,
// on settings of their own.
final class SettingsBackupFlowTests: XCTestCase {
    private var suite: TestDefaults!
    private var defaults: UserDefaults { suite.defaults }
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("Settings.plist") }
    private var said: [String] = []
    private var questions = 0, relaunches = 0, loginFailures = 0
    private var loginItem: [Bool] = []

    override func setUpWithError() throws {
        suite = TestDefaults("SettingsBackupFlowTests")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TuckawayFlow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        suite.remove()
    }

    private func flow(file url: URL?, confirms: Bool = true, loginItemWorks: Bool = true) -> SettingsBackupFlow {
        SettingsBackupFlow(
            defaults: defaults, chooseDestination: { url }, chooseFile: { url },
            confirmReplacing: { self.questions += 1; return confirms },
            alert: { self.said.append("\($0)|\($1)") },
            setAutoStart: { self.loginItem.append($0); return loginItemWorks },
            explainLoginItem: { self.loginFailures += 1 }, relaunch: { self.relaunches += 1 })
    }

    private func isUntouched() -> Bool {
        defaults.integer(forKey: "menuBarSpacerCount") == 3 && relaunches == 0 && loginItem.isEmpty
    }

    func testImportingAnExportBringsTheSettingsBackAndRelaunches() {
        defaults.set(3, forKey: "menuBarSpacerCount")
        defaults.set(true, forKey: "isAutoStart")
        flow(file: file).export()
        defaults.set(1, forKey: "menuBarSpacerCount")
        defaults.set("ellipsis", forKey: "expandIconStyle")
        flow(file: file).importSettings()
        XCTAssertEqual(defaults.integer(forKey: "menuBarSpacerCount"), 3)
        XCTAssertNil(defaults.persistentDomain(forName: suite.suiteName)?["expandIconStyle"], "not set when exporting")
        XCTAssertEqual(loginItem, [true])
        XCTAssertEqual([questions, relaunches, loginFailures], [1, 1, 0])
        XCTAssertEqual(said, [])
    }

    func testCancellingChangesNothing() throws {
        defaults.set(3, forKey: "menuBarSpacerCount")
        flow(file: nil).export()
        flow(file: nil).importSettings()
        XCTAssertEqual(questions, 0)
        try SettingsBackup.write([SettingsBackup.formatKey: 1, "menuBarSpacerCount": 1, "isAutoStart": true], to: file)
        flow(file: file, confirms: false).importSettings()
        XCTAssertEqual(questions, 1)
        XCTAssertTrue(isUntouched())
        XCTAssertEqual(said, [])
    }

    func testAFileThatCannotBeImportedIsExplainedAndChangesNothing() throws {
        defaults.set(3, forKey: "menuBarSpacerCount")
        let other = "This file isn’t a Tuckaway settings file.".localized
        let newer = "This file comes from a newer version of Tuckaway. Update Tuckaway, then try again.".localized
        let good = try SettingsBackup.data(from: [SettingsBackup.formatKey: 1, "hoverToExpand": true])
        func plist(_ value: Any) throws -> Data { try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0) }
        let cases: [(String, Data, String)] = [
            ("empty", Data(), other), ("not a property list", Data([0, 1, 2, 255]), other), ("cut off", good.prefix(good.count / 2), other),
            ("a list", try plist([1, 2]), other), ("another app's", try plist(["hoverToExpand": true]), other),
            // Importing it would have put every setting back to its default.
            ("no settings", try plist([SettingsBackup.formatKey: 1]), other),
            ("none usable", try plist([SettingsBackup.formatKey: 1, "isAutoHide": "maybe", "unknown": 1] as [String: Any]), other),
            ("only lists without a usable entry", try plist([
                SettingsBackup.formatKey: 1, "menuBarProfiles": ["Work": 5], "keptVisibleMenuBarApps": [42],
                "menuBarProfileApps": ["Work": "com.a"], "profileShortcuts": Data("{}".utf8)] as [String: Any]), other),
            ("newer", try plist([SettingsBackup.formatKey: 99, "hoverToExpand": true] as [String: Any]), newer),
        ]
        for (name, data, message) in cases {
            said = []
            try data.write(to: file)
            flow(file: file).importSettings()
            XCTAssertEqual(said, ["Couldn’t import settings".localized + "|" + message], name)
        }
        // The system knows why it can't be read.
        said = []
        flow(file: folder.appendingPathComponent("gone.plist")).importSettings()
        XCTAssertEqual(said.count, 1)
        XCTAssertFalse(said[0].hasSuffix(other), said[0])
        XCTAssertEqual(questions, 0)
        XCTAssertTrue(isUntouched())
    }

    func testAnExportThatCannotBeSavedIsExplained() {
        flow(file: folder.appendingPathComponent("missing/Settings.plist")).export()
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(said.first?.hasPrefix("Couldn’t export settings".localized + "|") == true)
    }

    // The rest was imported, so it still relaunches.
    func testALoginItemThatFailsIsExplained() throws {
        try SettingsBackup.write([SettingsBackup.formatKey: 1, "isAutoStart": true, "hoverToExpand": true], to: file)
        flow(file: file, loginItemWorks: false).importSettings()
        XCTAssertEqual([loginFailures, relaunches], [1, 1])
        XCTAssertTrue(defaults.bool(forKey: "hoverToExpand"))
        XCTAssertNil(defaults.persistentDomain(forName: suite.suiteName)?["isAutoStart"], "only Preferences changes it")

        // A file that doesn't mention it leaves it alone.
        try SettingsBackup.write([SettingsBackup.formatKey: 1, "hoverToExpand": true], to: file)
        flow(file: file).importSettings()
        XCTAssertEqual(loginItem, [true])
    }

    func testCancellingConfirmationLeavesExistingProfilesAndPreferencesUntouched() throws {
        defaults.set(3, forKey: "menuBarSpacerCount")
        defaults.set(true, forKey: "hoverToExpand")
        defaults.set("ellipsis", forKey: "expandIconStyle")
        defaults.set(["com.example.kept"], forKey: "keptVisibleMenuBarApps")
        let initialProfiles = MenuBarProfiles(
            profiles: ["Work": ["com.a"]],
            active: "Work",
            schedules: ["Work": ProfileSchedule(start: 540, end: 1020)],
            places: ["Work": ProfilePlace(latitude: 52.0, longitude: 4.0, radius: 200, label: "Office")]
        )
        UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles = initialProfiles
        let snapshot = try XCTUnwrap(defaults.persistentDomain(forName: suite.suiteName)) as NSDictionary

        try SettingsBackup.write([
            SettingsBackup.formatKey: 1,
            "menuBarSpacerCount": 1,
            "hoverToExpand": false,
            "expandIconStyle": "standard",
            "isAutoStart": true,
            "menuBarProfiles": ["Other": ["com.z"]],
        ], to: file)

        flow(file: file, confirms: false).importSettings()

        XCTAssertEqual([questions, relaunches, loginFailures], [1, 0, 0])
        XCTAssertEqual(loginItem, [])
        XCTAssertEqual(said, [])
        XCTAssertEqual(try XCTUnwrap(defaults.persistentDomain(forName: suite.suiteName)) as NSDictionary, snapshot)
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles, initialProfiles)
    }

    func testUnreadableDirectoryAndCorruptJSONFilesLeaveExistingDefaultsUntouched() throws {
        defaults.set(3, forKey: "menuBarSpacerCount")
        defaults.set("ellipsis", forKey: "expandIconStyle")
        let initialProfiles = MenuBarProfiles(profiles: ["Home": ["com.a"]], active: "Home")
        UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles = initialProfiles
        let snapshot = try XCTUnwrap(defaults.persistentDomain(forName: suite.suiteName)) as NSDictionary

        // Passing a directory fails reading as file data.
        said = []
        flow(file: folder).importSettings()
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(said[0].hasPrefix("Couldn’t import settings".localized + "|"))

        // Raw JSON bytes are not a valid property list backup.
        said = []
        try Data(#"{"TuckawaySettingsFormat": 1, "hoverToExpand": true}"#.utf8).write(to: file)
        flow(file: file).importSettings()
        XCTAssertEqual(said, ["Couldn’t import settings".localized + "|" + "This file isn’t a Tuckaway settings file.".localized])

        // A plist containing only unknown future keys has no usable settings.
        said = []
        let futureOnly = try PropertyListSerialization.data(
            fromPropertyList: [SettingsBackup.formatKey: 1, "futureOnlyKey": true],
            format: .xml, options: 0
        )
        try futureOnly.write(to: file)
        flow(file: file).importSettings()
        XCTAssertEqual(said, ["Couldn’t import settings".localized + "|" + "This file isn’t a Tuckaway settings file.".localized])

        XCTAssertEqual([questions, relaunches, loginFailures], [0, 0, 0])
        XCTAssertEqual(loginItem, [])
        XCTAssertEqual(try XCTUnwrap(defaults.persistentDomain(forName: suite.suiteName)) as NSDictionary, snapshot)
    }

    func testExportAndImportRoundTripsProfilesAndAutoStartFalse() {
        defaults.set(false, forKey: "isAutoStart")
        defaults.set("ellipsis", forKey: "expandIconStyle")
        let exportedProfiles = MenuBarProfiles(
            profiles: ["Work": ["com.a"], "Home": ["com.b"]],
            active: "Work",
            schedules: ["Work": ProfileSchedule(start: 540, end: 1020)],
            places: ["Home": ProfilePlace(latitude: 52.25, longitude: 4.5, radius: 150, label: "Home")]
        )
        UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles = exportedProfiles

        flow(file: file).export()

        defaults.set(true, forKey: "isAutoStart")
        defaults.set("standard", forKey: "expandIconStyle")
        UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles = MenuBarProfiles(profiles: ["Temp": ["com.x"]], active: "Temp")

        flow(file: file).importSettings()

        XCTAssertEqual(loginItem, [false])
        XCTAssertEqual([questions, relaunches, loginFailures], [1, 1, 0])
        XCTAssertEqual(said, [])
        XCTAssertEqual(defaults.string(forKey: "expandIconStyle"), "ellipsis")
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles, exportedProfiles)
    }
}
