//
//  GitHubReleaseTests.swift
//  TuckawayUnitTests
//

import XCTest

final class GitHubReleaseTests: XCTestCase {
    func testFailedRollbackPreservesTheOnlyBackup() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let work = root.appendingPathComponent("work")
        let destination = root.appendingPathComponent("Installed.app")
        let backup = work.appendingPathComponent("Previous.app")
        try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let id = "com.example.app"
        UpdateReplacementCleanup.discardWorkDirectory(work, destination: destination, backup: backup, bundleIdentifier: id, version: "1.0", expectedExecutableSize: 4)
        XCTAssertTrue(fileManager.fileExists(atPath: backup.path))

        // A half-moved bundle: there, but not a working app.
        try fileManager.createDirectory(at: destination.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        UpdateReplacementCleanup.discardWorkDirectory(work, destination: destination, backup: backup, bundleIdentifier: id, version: "1.0", expectedExecutableSize: 4)
        XCTAssertTrue(fileManager.fileExists(atPath: backup.path), "a broken destination doesn't count as installed")

        // A partly copied new version: right identifier, other version.
        let newer = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": "2.0"],
                                                       format: .xml, options: 0)
        try newer.write(to: destination.appendingPathComponent("Contents/Info.plist"))
        UpdateReplacementCleanup.discardWorkDirectory(work, destination: destination, backup: backup, bundleIdentifier: id, version: "1.0", expectedExecutableSize: 4)
        XCTAssertTrue(fileManager.fileExists(atPath: backup.path), "a half-copied update doesn't count as the installed app")

        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0",
                                                                         "CFBundleExecutable": "App"],
                                                       format: .xml, options: 0)
        try plist.write(to: destination.appendingPathComponent("Contents/Info.plist"))
        // A rollback that stopped partway: the old Info.plist, part of the program.
        let program = destination.appendingPathComponent("Contents/MacOS/App")
        try fileManager.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2]).write(to: program)
        UpdateReplacementCleanup.discardWorkDirectory(work, destination: destination, backup: backup, bundleIdentifier: id, version: "1.0", expectedExecutableSize: 4)
        XCTAssertTrue(fileManager.fileExists(atPath: backup.path), "a half-copied old app doesn't count either")

        try Data([1, 2, 3, 4]).write(to: program)
        UpdateReplacementCleanup.discardWorkDirectory(work, destination: destination, backup: backup, bundleIdentifier: id, version: "1.0", expectedExecutableSize: 4)
        XCTAssertFalse(fileManager.fileExists(atPath: work.path))

        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        try fileManager.removeItem(at: destination)
        UpdateReplacementCleanup.discardWorkDirectory(work, destination: destination, backup: backup, bundleIdentifier: id, version: "1.0", expectedExecutableSize: 4)
        XCTAssertFalse(fileManager.fileExists(atPath: work.path))
    }

    func testParsesTagsWithAndWithoutPrefix() {
        XCTAssertEqual(ReleaseVersion("v1.2.3")?.components, [1, 2, 3])
        XCTAssertEqual(ReleaseVersion("1.0")?.components, [1, 0])
        XCTAssertEqual(ReleaseVersion(" V2 ")?.components, [2])
    }

    func testRejectsNonNumericAndPrereleaseVersions() {
        XCTAssertNil(ReleaseVersion(""))
        XCTAssertNil(ReleaseVersion("v"))
        XCTAssertNil(ReleaseVersion("1.3.0-beta"))
        XCTAssertNil(ReleaseVersion("1..2"))
        XCTAssertNil(ReleaseVersion("latest"))
    }

    func testComparesNumericallyAndPadsMissingComponents() {
        XCTAssertLessThan(ReleaseVersion("1.9")!, ReleaseVersion("1.10")!)
        XCTAssertLessThan(ReleaseVersion("1.0.0")!, ReleaseVersion("1.0.1")!)
        XCTAssertEqual(ReleaseVersion("1.2")!, ReleaseVersion("1.2.0")!)
        XCTAssertFalse(ReleaseVersion("2.0")! < ReleaseVersion("1.99.99")!)
    }

    func testDecodesGitHubPayloadAndPicksAppArchive() throws {
        let json = """
        {
          "tag_name": "v1.1.0",
          "name": "Tuckaway 1.1.0",
          "body": "Notes",
          "html_url": "https://github.com/Bruno-Alumn/Tuckaway/releases/tag/v1.1.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {"name": "checksums.txt", "browser_download_url": "https://example.com/checksums.txt", "size": 10},
            {"name": "Other.zip", "browser_download_url": "https://example.com/Other.zip", "size": 20},
            {"name": "Tuckaway.zip", "browser_download_url": "https://example.com/Tuckaway.zip", "size": 30}
          ]
        }
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.version, ReleaseVersion("1.1.0"))
        XCTAssertEqual(release.appPackage?.name, "Tuckaway.zip")
        XCTAssertTrue(release.isUpdate(over: ReleaseVersion("1.0.0")!))
        XCTAssertFalse(release.isUpdate(over: ReleaseVersion("1.1")!))
        XCTAssertFalse(release.isUpdate(over: ReleaseVersion("1.2.0")!))
    }

    func testPrefersDiskImageOverZip() throws {
        let json = """
        {"tag_name": "v1.2.0", "name": null, "body": null,
         "html_url": "https://github.com/Bruno-Alumn/Tuckaway/releases/tag/v1.2.0",
         "draft": false, "prerelease": false, "assets": [
            {"name": "Tuckaway.zip", "browser_download_url": "https://example.com/Tuckaway.zip", "size": 30},
            {"name": "Other.dmg", "browser_download_url": "https://example.com/Other.dmg", "size": 40},
            {"name": "Tuckaway.dmg", "browser_download_url": "https://example.com/Tuckaway.dmg", "size": 50}
         ]}
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.appPackage?.name, "Tuckaway.dmg")
    }

    func testIgnoresDraftsAndPrereleases() throws {
        let json = """
        {"tag_name": "v9.0.0", "name": null, "body": null,
         "html_url": "https://github.com/Bruno-Alumn/Tuckaway/releases/tag/v9.0.0",
         "draft": false, "prerelease": true, "assets": []}
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertFalse(release.isUpdate(over: ReleaseVersion("1.0.0")!))
        XCTAssertNil(release.appPackage)
    }

    func testDownloadSizeMustMatchReleaseMetadata() {
        XCTAssertTrue(GitHubRelease.Asset.isCompleteDownload(size: 4_194_304, expected: 4_194_304))
        XCTAssertFalse(GitHubRelease.Asset.isCompleteDownload(size: 1_024, expected: 4_194_304))
        XCTAssertFalse(GitHubRelease.Asset.isCompleteDownload(size: 4_194_305, expected: 4_194_304))
        XCTAssertFalse(GitHubRelease.Asset.isCompleteDownload(size: 0, expected: 0))
    }
    func testUpdateCheckScheduleHandlesClockChanges() {
        let now = Date(timeIntervalSince1970: 100_000)
        XCTAssertTrue(UpdateCheckSchedule.isDue(lastCheck: nil, now: now, interval: 100))
        XCTAssertFalse(UpdateCheckSchedule.isDue(lastCheck: now.addingTimeInterval(-99), now: now, interval: 100))
        XCTAssertTrue(UpdateCheckSchedule.isDue(lastCheck: now.addingTimeInterval(-100), now: now, interval: 100))
        XCTAssertTrue(UpdateCheckSchedule.isDue(lastCheck: now.addingTimeInterval(1), now: now, interval: 100))
    }

    func testUpdateRequestIsFreshAndIdentifiesTheApp() {
        let url = URL(string: "https://example.com/releases/latest")!
        let request = GitHubRelease.updateRequest(url: url, currentVersion: "1.2.0")
        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.timeoutInterval, 20)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tuckaway/1.2.0")
    }

    func testUpdateNotesDropInstallSectionsAndMarkdown() {
        let body = """
        ## Install

        Download **Tuckaway.dmg** below and drag it into Applications.

        ## Fixes

        - **Rearranging icons is smoother.** See the [changelog](https://example.com).
        - `Updater` cleans up.
        """
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body),
                       "Fixes\n\n• Rearranging icons is smoother. See the changelog.\n• Updater cleans up.")
    }

    func testUpdateNotesPreserveIssueReferencesAtLineStart() {
        let body = "#437 Native hiding\ncontinues here.\n\n## Fixed\n\n- Clock clicks."
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body),
                       "#437 Native hiding\ncontinues here.\n\nFixed\n\n• Clock clicks.")
    }

    func testUpdateNotesCutAtAParagraph() {
        let body = "First paragraph.\n\nSecond paragraph that does not fit."
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body, limit: 30), "First paragraph.…")
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: "A very long single paragraph", limit: 6), "A very…")
    }

    // A list is one paragraph; a long one used to leave only its heading.
    func testUpdateNotesKeepTheListItemsThatFit() {
        let body = "## Fixed\n\n" + (1...50).map { "- Item \($0)" }.joined(separator: "\n")
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body, limit: 26), "Fixed\n\n• Item 1\n• Item 2…")
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body, limit: 25), "Fixed\n\n• Item 1\n• Item 2…")
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body, limit: 24), "Fixed\n\n• Item 1\n• Item 2…")
        XCTAssertEqual(GitHubRelease.updateNotes(fromMarkdown: body, limit: 23), "Fixed\n\n• Item 1…")
    }

    func testUpdateNotesAreNilWhenNothingIsLeft() {
        XCTAssertNil(GitHubRelease.updateNotes(fromMarkdown: ""))
        XCTAssertNil(GitHubRelease.updateNotes(fromMarkdown: "## Download\n\nGet the DMG."))
    }
}

final class SettingsBackupTests: XCTestCase {
    private var suite: TestDefaults!
    private var defaults: UserDefaults { suite.defaults }

    override func setUp() {
        super.setUp()
        suite = TestDefaults("SettingsBackupTests")
    }

    override func tearDown() {
        suite.remove()
        super.tearDown()
    }

    func testExportsOnlyTheUsersChoices() {
        defaults.set(true, forKey: "hoverToExpand")
        defaults.set(["com.example.kept"], forKey: "keptVisibleMenuBarApps")
        defaults.set(Date(), forKey: "lastUpdateCheck")
        defaults.set(["com.example.seen"], forKey: "knownMenuBarApps")
        defaults.set(120.0, forKey: "NSStatusItem Preferred Position hiddenbar_expandcollapse")

        let exported = SettingsBackup.export(from: defaults)
        XCTAssertEqual(exported["hoverToExpand"] as? Bool, true)
        XCTAssertEqual(exported["keptVisibleMenuBarApps"] as? [String], ["com.example.kept"])
        XCTAssertEqual(exported[SettingsBackup.formatKey] as? Int, SettingsBackup.format)
        XCTAssertNil(exported["lastUpdateCheck"], "this Mac's bookkeeping stays")
        XCTAssertNil(exported["knownMenuBarApps"])
        XCTAssertNil(exported["NSStatusItem Preferred Position hiddenbar_expandcollapse"], "positions belong to macOS")
    }

    func testRoundTripsThroughAFile() throws {
        defaults.set(15.0, forKey: "numberOfSecondForAutoHide")
        let data = try SettingsBackup.data(from: SettingsBackup.export(from: defaults))
        let imported = try SettingsBackup.importable(SettingsBackup.values(from: data))
        XCTAssertEqual(imported["numberOfSecondForAutoHide"] as? Double, 15)
        XCTAssertNil(imported[SettingsBackup.formatKey])
    }

    func testRejectsOtherFilesAndNewerFormats() throws {
        XCTAssertThrowsError(try SettingsBackup.importable(["hoverToExpand": true])) {
            XCTAssertEqual($0 as? SettingsBackup.ImportError, .notTuckawaySettings)
        }
        XCTAssertThrowsError(try SettingsBackup.importable([SettingsBackup.formatKey: SettingsBackup.format + 1])) {
            XCTAssertEqual($0 as? SettingsBackup.ImportError, .newerFormat)
        }
        let imported = try SettingsBackup.importable([SettingsBackup.formatKey: 1, "hoverToExpand": true, "somethingElse": 1])
        XCTAssertEqual(Set(imported.keys), ["hoverToExpand"], "unknown keys are dropped")
    }

    // One bad entry used to empty the whole list.
    func testKeepsTheGoodEntriesOfADamagedFile() throws {
        let key = GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                           carbonFlags: 1 << 8, characters: "h", keyCode: 4)
        let good = String(decoding: try JSONEncoder().encode(key), as: UTF8.self)
        let shortcuts = Data("{\"Work\": \(good), \"Home\": {\"keyCode\": 1}, \"Gone\": \(good)}".utf8)
        let imported = try SettingsBackup.importable([
            SettingsBackup.formatKey: 1,
            "menuBarProfiles": ["Work": ["a"], "Home": ["h"], "Play": [1], "": ["b"], " ": ["b"]] as [String: Any],
            "keptVisibleMenuBarApps": ["com.a", 5] as [Any],
            "activeMenuBarProfile": "Gone", "displayMenuBarProfile": "Work",
            "menuBarProfileSchedules": ["Work": [540, 1020], "Home": [5, 5], "Play": [1, 2], "Gone": [1, 2]] as [String: Any],
            "menuBarProfileApps": ["Work": 5, "Gone": "com.a"] as [String: Any],
            "menuBarProfilePlaces": ["Work": [52.1, 4.3, 200.0], "Gone": [0.0, 0.0, 1.0]],
            "profileShortcuts": shortcuts,
        ])
        XCTAssertEqual(imported["menuBarProfiles"] as? [String: [String]], ["Work": ["a"], "Home": ["h"]])
        XCTAssertEqual(imported["keptVisibleMenuBarApps"] as? [String], ["com.a"])
        XCTAssertNil(imported["activeMenuBarProfile"])
        XCTAssertEqual(imported["displayMenuBarProfile"] as? String, "Work")
        XCTAssertEqual(imported["menuBarProfileSchedules"] as? [String: [Int]], ["Work": [540, 1020]])
        XCTAssertEqual(imported["menuBarProfileApps"] as? [String: String], [:])
        XCTAssertEqual(imported["menuBarProfilePlaces"] as? [String: [Double]], ["Work": [52.1, 4.3, 200]])
        let kept = try JSONDecoder().decode([String: GlobalKeybindPreferences].self, from: XCTUnwrap(imported["profileShortcuts"] as? Data))
        XCTAssertEqual(kept.mapValues(\.keyCode), ["Work": 4])

        // Too large for a number, which raised an exception.
        _ = try SettingsBackup.importable([SettingsBackup.formatKey: 1, "menuBarProfiles": ["Work": ["a"]],
                                           "profileShortcuts": Data(#"{"Work": {"keyCode": -1e400}}"#.utf8)])

        for place in [[91, 0, 1], [0, 181, 1], [0, 0, 0], [0, 0, Double.infinity], [Double.nan, 0, 1], [0, 0]] {
            let imported = try SettingsBackup.importable([
                SettingsBackup.formatKey: 1, "menuBarProfiles": ["Work": ["a"]], "menuBarProfilePlaces": ["Work": place]])
            XCTAssertEqual(imported["menuBarProfilePlaces"] as? [String: [Double]], [:], "\(place)")
        }
    }

    // A wrong kind read as off, so a setting that's on by default went off.
    func testSettingsOfTheWrongKindAreDropped() throws {
        let imported = try SettingsBackup.importable([
            SettingsBackup.formatKey: 1, "isAutoHide": "maybe", "notchOverflowEnabled": ["a"], "automaticallyChecksForUpdates": Data(),
            "hoverToExpand": 1, "collapseWhenLocked": false, "numberOfSecondForAutoHide": true, "menuBarSpacerCount": Double.nan,
            "menuBarSpacerWidth": 16, "expandIconStyle": 3, "globalKey": "x", "menuBarProfiles": 5, "profileShortcuts": true])
        XCTAssertEqual(Set(imported.keys), ["hoverToExpand", "collapseWhenLocked", "menuBarSpacerWidth"])
        XCTAssertEqual(imported["hoverToExpand"] as? Bool, true)
        XCTAssertEqual(imported["collapseWhenLocked"] as? Bool, false)
    }

    // An arrow or a width Tuckaway doesn't have fell back to the default one, and a
    // file with nothing else reset every setting.
    func testChoicesTuckawayDoesntHaveAreDropped() throws {
        let unknown: [String: Any] = ["expandIconStyle": "sparkles", "menuBarSpacerWidth": 12]
        for (key, value) in unknown {
            XCTAssertThrowsError(try SettingsBackup.importable([SettingsBackup.formatKey: 1, key: value]), key) {
                XCTAssertEqual($0 as? SettingsBackup.ImportError, .notTuckawaySettings)
            }
        }
        let imported = try SettingsBackup.importable(unknown.merging([SettingsBackup.formatKey: 1, "hoverToExpand": true]) { $1 })
        XCTAssertEqual(imported as NSDictionary, ["hoverToExpand": true] as NSDictionary)
        for value in [16.5, -16, 1e300, Double.infinity, Double.nan, "Standard", "", true] as [Any] {
            XCTAssertThrowsError(try SettingsBackup.importable([SettingsBackup.formatKey: 1, "menuBarSpacerWidth": value, "expandIconStyle": value]), "\(value)")
        }
        for style in ExpandIconStyle.allCases {
            let imported = try SettingsBackup.importable([SettingsBackup.formatKey: 1, "expandIconStyle": style.rawValue])
            XCTAssertEqual(imported["expandIconStyle"] as? String, style.rawValue)
        }
        for width in MenuBarSpacers.Width.allCases {
            for saved in [width.rawValue, Double(width.rawValue), "\(width.rawValue)"] as [Any] {
                let imported = try SettingsBackup.importable([SettingsBackup.formatKey: 1, "menuBarSpacerWidth": saved])
                XCTAssertEqual(imported["menuBarSpacerWidth"] as? Int, width.rawValue)
            }
        }
    }

    // What `defaults write` leaves without a type works while Tuckaway runs, so it
    // must also survive a file.
    func testSettingsWrittenAsTextAreRead() throws {
        let imported = try SettingsBackup.importable([
            SettingsBackup.formatKey: 1, "isAutoHide": "NO", "hoverToExpand": "true", "numberOfSecondForAutoHide": "5",
            "menuBarSpacerWidth": "wide", "collapseWhenLocked": 2])
        XCTAssertEqual(imported as NSDictionary, ["isAutoHide": false, "hoverToExpand": true, "numberOfSecondForAutoHide": 5.0,
                                                  "collapseWhenLocked": true] as NSDictionary)
    }

    // Whatever Tuckaway saves itself must come back.
    func testEverySettingSurvivesARoundTrip() throws {
        let work = ["Work": ["a"]]
        func shortcut(_ keyCode: UInt32) -> GlobalKeybindPreferences {
            GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                     carbonFlags: 1 << 8, characters: "h", keyCode: keyCode)
        }
        let special: [String: Any] = [
            "globalKey": try JSONEncoder().encode(shortcut(4)), "presentationModeKey": try JSONEncoder().encode(shortcut(5)),
            "findHiddenIconKey": try JSONEncoder().encode(shortcut(6)), "profileShortcuts": try JSONEncoder().encode(["Work": shortcut(7)]),
            "numberOfSecondForAutoHide": 15.0, "menuBarSpacerCount": 2, "menuBarSpacerWidth": 16.0, "expandIconStyle": "standard",
            "keptVisibleMenuBarApps": ["com.a"], "menuBarProfiles": work, "activeMenuBarProfile": "Work", "displayMenuBarProfile": "Work",
            "menuBarProfileSchedules": ["Work": [540, 1020]], "menuBarProfileApps": ["Work": "com.b"],
            "menuBarProfilePlaces": ["Work": [52.0, 4.0, 200.0]], "menuBarProfilePlaceLabels": ["Work": "Office"],
        ]
        for settingKey in SettingsBackup.keys {
            defaults.set(special[settingKey] ?? true, forKey: settingKey)
        }
        let exported = SettingsBackup.export(from: defaults)
        let imported = try SettingsBackup.importable(SettingsBackup.values(from: SettingsBackup.data(from: exported)))
        XCTAssertEqual(Set(imported.keys), Set(SettingsBackup.keys))
    }

    // The values too, on a Mac that had others. A setting the first one never
    // changed goes back to its default there.
    func testAnotherMacEndsUpWithTheSameSettings() throws {
        let other = TestDefaults("SettingsBackupTests.other")
        defer { other.remove() }
        let shortcut = GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                                carbonFlags: 1 << 8, characters: "h", keyCode: 4)
        let shortcuts = try JSONEncoder().encode(["Work": shortcut])
        let mine: [String: Any] = [
            "isAutoHide": false, "hoverToExpand": true, "numberOfSecondForAutoHide": 30.0, "menuBarSpacerCount": 2, "expandIconStyle": "ellipsis",
            "keptVisibleMenuBarApps": ["com.a", "com.b"], "menuBarProfiles": ["Work": ["com.a"], "Home": []], "activeMenuBarProfile": "Home",
            "menuBarProfileSchedules": ["Work": [540, 1020]], "menuBarProfilePlaces": ["Home": [52.25, 4.5, 250.0]],
            "menuBarProfilePlaceLabels": ["Home": "Zuhause 🏠"], "profileShortcuts": shortcuts,
        ]
        mine.forEach { defaults.set($0.value, forKey: $0.key) }
        other.defaults.set(["Old": ["com.z"]], forKey: "menuBarProfiles")
        other.defaults.set("Work", forKey: "displayMenuBarProfile")
        other.defaults.set(true, forKey: "collapseWhenLocked")
        other.defaults.set(true, forKey: "isAutoStart")

        let data = try SettingsBackup.data(from: SettingsBackup.export(from: defaults))
        SettingsBackup.apply(try SettingsBackup.importable(SettingsBackup.values(from: data)), to: other.defaults)
        var arrived = try XCTUnwrap(other.defaults.persistentDomain(forName: other.suiteName))
        XCTAssertEqual(arrived.removeValue(forKey: "isAutoStart") as? Bool, true, "only Preferences changes the login item")
        let arrivedShortcuts = try XCTUnwrap(arrived.removeValue(forKey: "profileShortcuts") as? Data)
        XCTAssertEqual(try JSONDecoder().decode([String: GlobalKeybindPreferences].self, from: arrivedShortcuts).mapValues(\.description),
                       ["Work": shortcut.description])
        XCTAssertEqual(arrived as NSDictionary, mine.filter { $0.key != "profileShortcuts" } as NSDictionary)
    }

    // 24:00 is midnight: [1440, 60] never started before it. Only a whole day
    // needs it as its end.
    func testMidnightIsWrittenOneWay() throws {
        let cases: [([Int], [Int]?)] = [([1440, 60], [0, 60]), ([540, 1440], [540, 0]), ([0, 1440], [0, 1440]),
                                        ([1440, 0], nil), ([1440, 1440], nil), ([-1, 5], nil), ([5, 1441], nil), ([5], nil)]
        for (saved, expected) in cases {
            let imported = try SettingsBackup.importable([
                SettingsBackup.formatKey: 1, "menuBarProfiles": ["Work": ["a"]], "menuBarProfileSchedules": ["Work": saved]])
            XCTAssertEqual((imported["menuBarProfileSchedules"] as? [String: [Int]])?["Work"], expected, "\(saved)")
        }
    }

    // Settings refuses the same keys twice; a file could still bring them in.
    func testOnlyTheFirstOfTwoEqualShortcutsIsImported() throws {
        func keys(_ keyCode: UInt32, flags: UInt32 = 1 << 8) -> GlobalKeybindPreferences {
            GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                     carbonFlags: flags, characters: "h", keyCode: keyCode)
        }
        let encoder = JSONEncoder()
        let imported = try SettingsBackup.importable([
            SettingsBackup.formatKey: 1, "menuBarProfiles": ["A": [], "B": [], "C": [], "D": []] as [String: [String]],
            "globalKey": encoder.encode(keys(4)), "presentationModeKey": encoder.encode(keys(4)), "findHiddenIconKey": encoder.encode(keys(5)),
            "profileShortcuts": encoder.encode(["A": keys(6), "B": keys(6), "C": keys(5), "D": keys(7, flags: 0)])])
        XCTAssertNotNil(imported["globalKey"])
        XCTAssertNil(imported["presentationModeKey"])
        XCTAssertNotNil(imported["findHiddenIconKey"])
        let profiles = try JSONDecoder().decode([String: GlobalKeybindPreferences].self, from: XCTUnwrap(imported["profileShortcuts"] as? Data))
        XCTAssertEqual(profiles.mapValues(\.keyCode), ["A": 6], "one per combination, and none without a modifier")
    }

    func testAnImportedKeptAppIsntAskedAbout() throws {
        defaults.set(["com.a", "com.b"], forKey: "pendingMenuBarApps")
        SettingsBackup.apply(["keptVisibleMenuBarApps": ["com.a"]], to: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: "pendingMenuBarApps"), ["com.b"])
        XCTAssertEqual(defaults.stringArray(forKey: "keptVisibleMenuBarApps"), ["com.a"])
    }

    func testExportingReplacesTheFileWhole() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TuckawayExport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Settings.plist")
        try SettingsBackup.write([SettingsBackup.formatKey: 1], to: file)
        let inode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        try SettingsBackup.write([SettingsBackup.formatKey: 1, "hoverToExpand": true], to: file)
        XCTAssertEqual(try SettingsBackup.values(from: Data(contentsOf: file))["hoverToExpand"] as? Bool, true)
        XCTAssertNotEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int, inode,
                          "a new file, not written over the old one")
    }

    // Any value under any key: importing, reading and exporting must hold up, and
    // what was read must survive another round. The seed makes failures repeatable.
    func testImportingNonsense() throws {
        var generator = SeededGenerator(state: 20261226)
        let numbers: [Double] = [0, -1, 1, 540.5, 1e300, -1e300, .infinity, .nan, 4_294_967_296]
        func value(_ depth: Int) -> Any {
            switch Int.random(in: 0..<(depth > 2 ? 6 : 8), using: &generator) {
            case 0: return Bool.random(using: &generator)
            case 1: return Int.random(in: -2...2000, using: &generator)
            case 2: return numbers.randomElement(using: &generator)!
            case 3: return ["", "Work", "Home", "com.a", "💥"].randomElement(using: &generator)!
            case 4: return Data((0..<8).map { _ in UInt8.random(in: 0...255, using: &generator) })
            case 5: return Date(timeIntervalSince1970: 0)
            case 6: return (0..<Int.random(in: 0...3, using: &generator)).map { _ in value(depth + 1) }
            default:
                var dictionary: [String: Any] = [:]
                for key in ["Work", "Home", "", "Gone"] where Bool.random(using: &generator) { dictionary[key] = value(depth + 1) }
                return dictionary
            }
        }
        var refused = 0
        for round in 0..<200 {
            var plist: [String: Any] = [SettingsBackup.formatKey: 1]
            for key in SettingsBackup.keys where Bool.random(using: &generator) { plist[key] = value(0) }
            if Bool.random(using: &generator) { plist["menuBarProfiles"] = ["Work": ["a"], "Home": value(1)] as [String: Any] }
            // Refused only when nothing in it could be used.
            do {
                SettingsBackup.apply(try SettingsBackup.importable(plist), to: defaults)
            } catch SettingsBackup.ImportError.notTuckawaySettings {
                refused += 1
                continue
            }
            let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
            var profiles = store.profiles
            let names = Set(profiles.names)
            XCTAssertTrue(names.isSuperset(of: Set(profiles.schedules.keys).union(profiles.places.keys).union(profiles.appTriggers.keys)),
                          "round \(round)")
            profiles.timeChanged(minute: 600)
            profiles.displaysChanged(external: true)
            profiles.locationChanged(latitude: 52, longitude: 4)
            store.profiles = profiles
            XCTAssertEqual(store.profiles, profiles, "round \(round)")
            // Tuckaway itself always has some, from its registered defaults.
            let settings = SettingsBackup.export(from: defaults).merging(["isAutoHide": true]) { saved, _ in saved }
            let exported = try SettingsBackup.data(from: settings)
            _ = try SettingsBackup.importable(SettingsBackup.values(from: exported))
        }
        XCTAssertLessThan(refused, 5)
    }

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testExportMidDisplaySwitchKeepsTheUsersChoice() {
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        var profiles = MenuBarProfiles(profiles: ["Desk": ["a"], "Laptop": ["b"], "Play": ["c"]], active: "Laptop",
                                       displayProfile: "Desk")
        profiles.displaysChanged(external: true)
        store.profiles = profiles
        XCTAssertEqual(defaults.string(forKey: "activeMenuBarProfile"), "Desk")
        XCTAssertEqual(SettingsBackup.export(from: defaults)["activeMenuBarProfile"] as? String, "Laptop")

        // Picked by hand while docked: that's the choice, not the one before.
        store.profiles.active = "Play"
        XCTAssertEqual(SettingsBackup.export(from: defaults)["activeMenuBarProfile"] as? String, "Play")

        profiles.displaysChanged(external: false)
        profiles.active = nil
        profiles.displaysChanged(external: true)
        store.profiles = profiles
        XCTAssertNil(SettingsBackup.export(from: defaults)["activeMenuBarProfile"])
    }

    // A switch in progress from the old settings would keep the imported
    // schedule from ever starting.
    func testImportingForgetsSwitchesInProgress() throws {
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        var profiles = MenuBarProfiles(profiles: ["Work": ["a"], "Home": ["b"]], active: "Home")
        profiles.setSchedule(ProfileSchedule(start: 540, end: 1020), for: "Work")
        profiles.timeChanged(minute: 600)
        store.profiles = profiles
        XCTAssertEqual(store.profiles.active, "Work")

        let file = try SettingsBackup.importable(SettingsBackup.export(from: defaults))
        SettingsBackup.apply(file, to: defaults)
        XCTAssertEqual(store.profiles.active, "Home")
        profiles = store.profiles
        profiles.timeChanged(minute: 601)
        XCTAssertEqual(profiles.active, "Work")
        profiles.timeChanged(minute: 1020)
        XCTAssertEqual(profiles.active, "Home")
    }

    func testCorruptShortcutJSONAndUnknownFutureKeysAreDropped() throws {
        XCTAssertThrowsError(try SettingsBackup.values(from: Data(#"{"TuckawaySettingsFormat": 1, "hoverToExpand": true}"#.utf8))) {
            XCTAssertEqual($0 as? SettingsBackup.ImportError, .notTuckawaySettings)
        }
        XCTAssertThrowsError(try SettingsBackup.values(from: Data("not a plist".utf8))) {
            XCTAssertEqual($0 as? SettingsBackup.ImportError, .notTuckawaySettings)
        }

        let corruptOnly: [String: Any] = [
            SettingsBackup.formatKey: 1,
            "globalKey": Data("{not json".utf8),
            "presentationModeKey": Data("[1,2,3]".utf8),
            "findHiddenIconKey": Data(),
            "profileShortcuts": Data("{broken".utf8),
            "futureFeatureFlag": true,
            "futureNestedConfig": ["mode": "auto"],
        ]
        XCTAssertThrowsError(try SettingsBackup.importable(corruptOnly)) {
            XCTAssertEqual($0 as? SettingsBackup.ImportError, .notTuckawaySettings)
        }

        var withValid = corruptOnly
        withValid["hoverToExpand"] = true
        let imported = try SettingsBackup.importable(withValid)
        XCTAssertEqual(Set(imported.keys), ["hoverToExpand"])
        XCTAssertEqual(imported["hoverToExpand"] as? Bool, true)
    }

    func testOutOfRangeNumericValuesAndCoordinateBoundaries() throws {
        for badNumber in ["inf", "-inf", "nan", "abc", Double.infinity, -Double.infinity, Double.nan, true, false] as [Any] {
            let plist: [String: Any] = [
                SettingsBackup.formatKey: 1,
                "hoverToExpand": true,
                "numberOfSecondForAutoHide": badNumber,
                "menuBarSpacerCount": badNumber,
            ]
            let imported = try SettingsBackup.importable(plist)
            XCTAssertNil(imported["numberOfSecondForAutoHide"], "expected drop for \(badNumber)")
            XCTAssertNil(imported["menuBarSpacerCount"], "expected drop for \(badNumber)")
        }

        // Finite out-of-range numeric values still import cleanly without throwing; Preferences clamps on read.
        let extreme = try SettingsBackup.importable([
            SettingsBackup.formatKey: 1,
            "numberOfSecondForAutoHide": 99_999.0,
            "menuBarSpacerCount": -5,
        ])
        XCTAssertEqual((extreme["numberOfSecondForAutoHide"] as? NSNumber)?.doubleValue, 99_999.0)
        XCTAssertEqual((extreme["menuBarSpacerCount"] as? NSNumber)?.intValue, -5)

        // Exact latitude/longitude boundaries are accepted; values just outside or with negative radius are dropped.
        let boundaryPlaces = try SettingsBackup.importable([
            SettingsBackup.formatKey: 1,
            "menuBarProfiles": ["Min": ["com.a"], "Max": ["com.b"], "BadLat": ["c"], "BadLon": ["d"], "BadRad": ["e"]],
            "menuBarProfilePlaces": [
                "Min": [-90.0, -180.0, 0.001],
                "Max": [90.0, 180.0, 5000.0],
                "BadLat": [-90.1, 0.0, 100.0],
                "BadLon": [0.0, -180.1, 100.0],
                "BadRad": [0.0, 0.0, -50.0],
            ],
        ])
        let places = try XCTUnwrap(boundaryPlaces["menuBarProfilePlaces"] as? [String: [Double]])
        XCTAssertEqual(places, ["Min": [-90.0, -180.0, 0.001], "Max": [90.0, 180.0, 5000.0]])
    }

    func testFileRoundTripPreservesProfilesSchedulesAppTriggersPlacesAndLabels() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TuckawayBackupRoundTrip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let restored = TestDefaults("SettingsBackupTests.restored")
        defer { restored.remove() }

        let expected = MenuBarProfiles(
            profiles: ["Work": ["com.a", "com.b"], "Home": ["com.c"], "Travel": []],
            active: "Home",
            displayProfile: "Work",
            schedules: [
                "Work": ProfileSchedule(start: 540, end: 1020),
                "Home": ProfileSchedule(start: 1320, end: 420),
                "Travel": ProfileSchedule(start: 0, end: 1440),
            ],
            appTriggers: ["Work": "com.apple.dt.Xcode", "Travel": "com.example.vpn"],
            places: [
                "Work": ProfilePlace(latitude: 52.3676, longitude: 4.9041, radius: 250, label: "Office"),
                "Home": ProfilePlace(latitude: -33.8688, longitude: 151.2093, radius: 100, label: "Home"),
            ]
        )
        UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles = expected

        let file = folder.appendingPathComponent("ProfilesBackup.plist")
        try SettingsBackup.write(SettingsBackup.export(from: defaults), to: file)
        let imported = try SettingsBackup.values(at: file)
        SettingsBackup.apply(imported, to: restored.defaults)

        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: restored.defaults).profiles, expected)
    }
}
