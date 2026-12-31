//
//  UpdaterToolTests.swift
//  TuckawayTests
//

#if HIDDENBAR_NATIVE_VISIBILITY
import XCTest
@testable import Tuckaway

final class UpdaterToolTests: XCTestCase {
    // 1.3.0 ran /usr/bin/diskutil, which doesn't exist, so every update on
    // macOS 27 failed as "didn't contain a valid copy of Tuckaway".
    func testInstallerToolsExist() {
        for tool in Updater.Tool.all {
            XCTAssertTrue(FileManager.default.isExecutableFile(atPath: tool), tool)
        }
    }

    // Downloaded and checked in full, and only then it couldn't be moved away.
    func testACopyAnotherAccountInstalledIsntReplaced() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = folder.appendingPathComponent("X.app")
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        XCTAssertTrue(Updater.isReplaceable(app))
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.path)
        XCTAssertFalse(Updater.isReplaceable(app))
    }
}

final class UpdaterCheckTests: XCTestCase {
    private var answers: [(Data?, URLResponse?, Error?) -> Void] = []
    private var delivered: [() -> Void] = []
    private var alerts: [String] = []
    private var messages: [String] = []
    private var whileAlertIsOpen: () -> Void = {}
    private var timesBroughtForward = 0
    private var updater: Updater!
    private var defaults: TestDefaults!

    override func setUp() {
        super.setUp()
        defaults = TestDefaults("Updater")
        Preferences.store = defaults.defaults
        updater = Updater(fetch: { [unowned self] in answers.append($1) }, deliver: { [unowned self] in delivered.append($0) },
                          present: { [unowned self] in
                              alerts.append($0.messageText)
                              messages.append($0.informativeText)
                              whileAlertIsOpen()
                              return .alertSecondButtonReturn
                          }, bringForward: { [unowned self] in timesBroughtForward += 1 })
    }

    override func tearDown() {
        Preferences.store = .standard
        defaults.remove()
        super.tearDown()
    }

    private func answer(_ index: Int, version: String) {
        let json = #"{"tag_name": "v\#(version)", "html_url": "https://example.com", "draft": false, "prerelease": false, "assets": []}"#
        answers[index](Data(json.utf8), HTTPURLResponse(url: Updater.latestReleaseURL, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
    }

    // An alert opened straight from the network's callback, or from the main
    // queue, would hold up everything else there.
    func testTheAnswerWaitsForTheRunLoop() {
        updater.checkForUpdates()
        answer(0, version: "999.0")
        XCTAssertEqual(alerts, [])
        delivered.removeFirst()()
        XCTAssertEqual(alerts, [String(format: "Tuckaway %@ is available".localized, "999.0")])
    }

    // The arrow's menu may still work then. A check left running made Install
    // do nothing.
    func testNoCheckStartsWhileAnUpdateIsOffered() {
        whileAlertIsOpen = { [unowned self] in updater.checkForUpdates() }
        updater.checkForUpdates()
        answer(0, version: "999.0")
        delivered.removeFirst()()
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(timesBroughtForward, 1, "it may be behind other windows")
        whileAlertIsOpen = { [unowned self] in updater.check(userInitiated: false) }
        updater.checkForUpdates()
        answer(1, version: "999.0")
        delivered.removeFirst()()
        XCTAssertEqual(timesBroughtForward, 1, "nobody asked")
        whileAlertIsOpen = {}
        updater.checkForUpdates()
        XCTAssertEqual(answers.count, 3, "once it's answered")
    }

    func testAskingDuringTheDailyCheckGetsAnAnswer() {
        updater.check(userInitiated: false)
        answers[0](nil, nil, nil)
        delivered.removeFirst()()
        XCTAssertEqual(alerts, [], "nobody asked")
        updater.check(userInitiated: false)
        updater.checkForUpdates()
        answers[1](nil, nil, nil)
        delivered.removeFirst()()
        XCTAssertEqual(alerts.count, 1)
    }

    // Asked with the message about the check before still open.
    func testAskingDuringAnEarlierAnswerIsAnsweredToo() {
        whileAlertIsOpen = { [unowned self] in
            whileAlertIsOpen = {}
            updater.check(userInitiated: false)
            updater.checkForUpdates()
        }
        updater.checkForUpdates()
        answers[0](nil, nil, nil)
        delivered.removeFirst()()
        answers[1](nil, nil, nil)
        delivered.removeFirst()()
        XCTAssertEqual(alerts.count, 2)
    }

    func testAskingBringsAnyOpenMessageForward() {
        whileAlertIsOpen = { [unowned self] in
            updater.check(userInitiated: false)
            XCTAssertEqual(timesBroughtForward, 0, "nobody asked")
            updater.checkForUpdates()
        }
        updater.checkForUpdates()
        answers[0](nil, nil, nil)
        delivered.removeFirst()()
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(timesBroughtForward, 1)
        updater.checkForUpdates()
        XCTAssertEqual(timesBroughtForward, 1, "none is open")
    }

    // A daily check says nothing when it fails, so Settings does.
    func testSettingsKnowsHowTheLastCheckWent() {
        var said: [Bool] = []
        let token = NotificationCenter.default.addObserver(forName: .updateCheckChanged, object: updater, queue: nil) { [unowned self] _ in
            said.append(updater.isChecking)
        }
        defer { NotificationCenter.default.removeObserver(token) }
        updater.check(userInitiated: false)
        answers[0](nil, nil, URLError(.notConnectedToInternet))
        delivered.removeFirst()()
        XCTAssertEqual(updater.lastFailure, .noConnection)
        XCTAssertNil(Preferences.lastUpdateCheck, "still due")

        updater.check(userInitiated: false)
        answers[1](Data(), HTTPURLResponse(url: Updater.latestReleaseURL, statusCode: 403, httpVersion: nil, headerFields: nil), nil)
        delivered.removeFirst()()
        XCTAssertEqual(updater.lastFailure, .badAnswer)

        updater.check(userInitiated: false)
        answer(2, version: "0.1")
        delivered.removeFirst()()
        XCTAssertNil(updater.lastFailure)
        XCTAssertNotNil(Preferences.lastUpdateCheck)
        XCTAssertEqual(said, [true, false, true, false, true, false])
        XCTAssertEqual(alerts, [], "nobody asked")
    }

    func testAFailedManualCheckIsTriedAgainThatDay() {
        Preferences.automaticallyChecksForUpdates = true
        Preferences.lastUpdateCheck = Date()
        updater.checkIfDue()
        XCTAssertEqual(answers.count, 0, "checked today")
        updater.checkForUpdates()
        answers[0](nil, nil, URLError(.notConnectedToInternet))
        delivered.removeFirst()()
        updater.checkIfDue()
        XCTAssertEqual(answers.count, 2)
        Preferences.automaticallyChecksForUpdates = false
        answers[1](nil, nil, URLError(.notConnectedToInternet))
        delivered.removeFirst()()
        updater.checkIfDue()
        XCTAssertEqual(answers.count, 2, "turned off")
    }

    func testTheAlertSaysWhatWentWrong() {
        updater.checkForUpdates()
        answers[0](nil, HTTPURLResponse(url: Updater.latestReleaseURL, statusCode: 429, httpVersion: nil, headerFields: nil), nil)
        delivered.removeFirst()()
        updater.checkForUpdates()
        answers[1](nil, nil, URLError(.timedOut))
        delivered.removeFirst()()
        XCTAssertEqual(messages, [Updater.CheckFailure.badAnswer.message, Updater.CheckFailure.noConnection.message])
    }

    func testSettingsFollowsAnUpdateCheck() {
        let settings = PreferencesViewController.initWithStoryboard()
        _ = settings.view
        var redraws = 0
        let watching = settings.model.objectWillChange.sink { redraws += 1 }
        defer { watching.cancel() }
        updater.check(userInitiated: false)
        XCTAssertEqual(redraws, 1)
        answers[0](nil, nil, nil)
        delivered.removeFirst()()
        XCTAssertEqual(redraws, 2)
    }

    func testTheUpdatesRowSaysWhatIsKnown() {
        func details(_ lastCheck: Date?, _ failure: Updater.CheckFailure?, isChecking: Bool = false) -> [String] {
            UpdateStatusRow(version: "1.0", lastCheck: lastCheck, failure: failure, isChecking: isChecking) {}.details
        }
        let date = Date(timeIntervalSince1970: 0)
        let checked = String(format: "Last checked: %@".localized, date.formatted(date: .abbreviated, time: .shortened))
        let failed = "Couldn’t check for updates".localized
        XCTAssertEqual(details(nil, nil), [])
        XCTAssertEqual(details(date, nil), [checked])
        XCTAssertEqual(details(date, .badAnswer), [failed, Updater.CheckFailure.badAnswer.message, checked])
        XCTAssertEqual(details(nil, .noConnection), [failed, Updater.CheckFailure.noConnection.message])
        XCTAssertEqual(details(date, .noConnection, isChecking: true), [checked])
    }

    func testAskingTwiceAnswersOnce() {
        updater.checkForUpdates()
        updater.checkForUpdates()
        XCTAssertEqual(answers.count, 1)
        answers[0](nil, nil, nil)
        delivered.removeFirst()()
        XCTAssertEqual(alerts, ["Couldn’t check for updates".localized])
        XCTAssertNil(Preferences.lastUpdateCheck, "no answer, so not a check")
    }
}

final class UpdaterInstallTests: XCTestCase {
    private var finish: ((URL?, URLResponse?, Error?) -> Void)?
    private var progress = Progress(totalUnitCount: 100)
    private var prepared: () throws -> URL = { throw Updater.UpdateError.invalidArchive }
    private var alerts: [NSAlert] = []
    private var whileAlertIsOpen: () -> Void = {}
    private var shown: [UpdateProgressWindowController] = []
    private var swapped: [URL] = []
    private var updater: Updater!
    private var defaults: TestDefaults!
    private var release = Data()
    private let ok = HTTPURLResponse(url: Updater.latestReleaseURL, statusCode: 200, httpVersion: nil, headerFields: nil)

    override func setUp() {
        super.setUp()
        defaults = TestDefaults("UpdaterInstall")
        UpdateProgressWindowController.onMain = { $0() }
        Preferences.store = defaults.defaults
        release = Data(##"{"tag_name": "v999.0", "html_url": "https://example.com", "draft": false, "prerelease": false, "body": "\n### Fixed\n- Less.\n### Added\n- More.", "assets": [{"name": "Tuckaway.dmg", "size": 1, "browser_download_url": "https://example.com/Tuckaway.dmg"}]}"##.utf8)
        updater = Updater(fetch: { [unowned self] in $1(release, ok, nil) }, deliver: { $0() },
                          present: { [unowned self] in
                              alerts.append($0)
                              whileAlertIsOpen()
                              // Install; anything after that, Cancel.
                              return alerts.count == 1 ? .alertFirstButtonReturn : .alertSecondButtonReturn
                          }, bringForward: {},
                          download: { [unowned self] in finish = $1; return progress },
                          prepare: { [unowned self] _, _, _ in try prepared() },
                          showProgress: { [unowned self] in shown.append($0) },
                          swap: { [unowned self] in swapped.append($1) })
    }

    override func tearDown() {
        UpdateProgressWindowController.onMain = { DispatchQueue.main.async(execute: $0) }
        Preferences.store = .standard
        defaults.remove()
        super.tearDown()
    }

    private func cancelButton(_ view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == "Cancel".localized { return button }
        return view.subviews.lazy.compactMap { self.cancelButton($0) }.first
    }

    // A folder like the one the real thing makes.
    private func workFolder() throws -> (folder: URL, app: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TuckawayUpdate-Test-\(UUID().uuidString)")
        let app = folder.appendingPathComponent("extracted/Tuckaway.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        return (folder, app)
    }

    func testTheOfferShowsWhatIsNewFirst() throws {
        updater.checkForUpdates()
        let scroll = try XCTUnwrap(alerts.first?.accessoryView as? NSScrollView)
        XCTAssertEqual((scroll.documentView as? NSTextView)?.string, "Added\n•\tMore.\nFixed\n•\tLess.")
        XCTAssertLessThan(scroll.frame.height, 200, "no taller than a short release needs")
    }

    func testAnInstallShowsWhatItIsDoingUntilTheSwap() throws {
        updater.checkForUpdates()
        XCTAssertEqual(shown.map(\.title), [String(format: "Downloading Tuckaway %@…".localized, "999.0")])
        updater.checkForUpdates()
        XCTAssertEqual(shown.count, 2, "asked again: the same window, and no message")
        XCTAssertTrue(shown[0] === shown[1])
        XCTAssertEqual(alerts.count, 1)
        XCTAssertNil(shown[0].fraction)
        progress.completedUnitCount = 60
        XCTAssertEqual(shown[0].fraction, 0.6)
        let app = URL(fileURLWithPath: "/nowhere/extracted/Tuckaway.app")
        prepared = { [unowned self] in
            XCTAssertEqual(shown[0].title, String(format: "Installing Tuckaway %@…".localized, "999.0"))
            shown[0].show(fraction: 0.9)
            XCTAssertNil(shown[0].fraction, "a late report about the download")
            return app
        }
        finish?(app, ok, nil)
        XCTAssertEqual(swapped, [app])
        XCTAssertNil(updater.installing)
    }

    func testLongNotesScroll() throws {
        let body = "### Added\\n" + String(repeating: "- Something new.\\n", count: 60)
        release = Data(String(decoding: release, as: UTF8.self).replacingOccurrences(of: "- More.", with: body).utf8)
        updater.checkForUpdates()
        let scroll = try XCTUnwrap(alerts.first?.accessoryView as? NSScrollView)
        XCTAssertEqual(scroll.frame.height, 200)
        XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).frame.height, 900)
    }

    // The first one is still unpacking when the second starts.
    func testACancelledInstallLeavesTheNextOneAlone() throws {
        let (folder, app) = try workFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        updater.checkForUpdates()
        let finishFirst = finish
        try XCTUnwrap(cancelButton(shown[0].window?.contentView)).performClick(nil)
        alerts = []
        updater.checkForUpdates()
        let second = try XCTUnwrap(updater.installing)
        prepared = { app }
        finishFirst?(app, ok, nil)
        XCTAssertEqual(swapped, [])
        XCTAssertTrue(updater.installing === second)
        XCTAssertEqual(shown[0].title, second.title, "the closed window doesn't move on either, and say so to VoiceOver")
        XCTAssertEqual(second.title, String(format: "Downloading Tuckaway %@…".localized, "999.0"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testAFailedInstallSaysSoAndCanBeTriedAgain() {
        whileAlertIsOpen = { [unowned self] in if alerts.count == 2 { XCTAssertNil(updater.installing, "the message is alone") } }
        updater.checkForUpdates()
        finish?(nil, nil, URLError(.timedOut))
        XCTAssertEqual(alerts.last?.messageText, "The update couldn’t be installed".localized)
        XCTAssertEqual(alerts.count, 2)
        updater.checkForUpdates()
        XCTAssertEqual(alerts.count, 3, "offered again")
    }

    func testCancellingStopsTheDownloadWithoutAMessage() throws {
        updater.checkForUpdates()
        try XCTUnwrap(cancelButton(shown[0].window?.contentView)).performClick(nil)
        XCTAssertTrue(progress.isCancelled)
        XCTAssertNil(updater.installing)
        finish?(nil, nil, URLError(.cancelled))
        XCTAssertEqual(alerts.count, 1)
    }

    // Cancelled while the copy was being checked: the installed app stays, and
    // the copy goes.
    func testCancellingLateThrowsTheCopyAway() throws {
        let (folder, app) = try workFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        updater.checkForUpdates()
        prepared = { [unowned self] in
            cancelButton(shown[0].window?.contentView)?.performClick(nil)
            return app
        }
        finish?(app, ok, nil)
        XCTAssertEqual(swapped, [])
        XCTAssertEqual(alerts.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}

private extension Process {
    // waitUntilExit runs the run loop, in which macOS 15 frees status items of
    // earlier tests and crashes.
    func runToEnd() throws {
        let ended = DispatchSemaphore(value: 0)
        terminationHandler = { _ in ended.signal() }
        try run()
        ended.wait()
    }
}

final class UpdaterRelaunchScriptTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RelaunchScriptTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // A fake `open` that counts its calls, and a fake `pgrep` that reports the
    // app running from the given call on.
    private func run(runningFromCall: Int) throws -> (opens: Int, workFolderLeft: Bool) {
        let count = folder.appendingPathComponent("count")
        return try run(app: "/Applications/Example.app",
                       pgrep: "[ \"$(/usr/bin/wc -l < \"\(count.path)\")\" -ge \(runningFromCall) ]")
    }

    private func run(app: String, pgrep script: String) throws -> (opens: Int, workFolderLeft: Bool) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("count"))
        let count = folder.appendingPathComponent("count")
        let open = folder.appendingPathComponent("open")
        let pgrep = folder.appendingPathComponent("pgrep")
        let work = folder.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try "#!/bin/sh\necho x >> \"\(count.path)\"\n".write(to: open, atomically: true, encoding: .utf8)
        try "#!/bin/sh\n\(script)\n".write(to: pgrep, atomically: true, encoding: .utf8)
        for tool in [open, pgrep] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }

        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The "old process" is one that has already exited.
        shell.arguments = ["-c", Updater.relaunchScript, "test", "999999", app,
                           work.path, open.path, pgrep.path, "0", "0"]
        try shell.runToEnd()
        let opens = (try? String(contentsOf: count, encoding: .utf8))?.split(separator: "\n").count ?? 0
        return (opens, FileManager.default.fileExists(atPath: work.path))
    }

    func testRetriesUntilTheAppIsRunning() throws {
        let result = try run(runningFromCall: 3)
        XCTAssertEqual(result.opens, 3)
        XCTAssertFalse(result.workFolderLeft)
    }

    func testOpensOnceWhenTheFirstTryWorks() throws {
        XCTAssertEqual(try run(runningFromCall: 1).opens, 1)
    }

    // pgrep takes a regular expression, and never found the app in one of these.
    func testFindsTheAppInAFolderWithSpecialCharacters() throws {
        for path in ["/Applications/Tuckaway (1).app", "/Apps [old]/C++/Tuckaway.app", #"/a.b*c?d^e$f{2}|g\h/Tuckaway.app"#] {
            XCTAssertEqual(try run(app: path).opens, 1, path)
        }
        XCTAssertEqual(try run(app: "/Applications/Tuckaway.app", running: "/Applications/Tuckaway2app").opens, 10,
                       "a dot is only a dot")
    }

    // `app` as the script gets it, with `running` in the list of processes.
    private func run(app: String, running: String? = nil) throws -> (opens: Int, workFolderLeft: Bool) {
        let processes = folder.appendingPathComponent("processes")
        try "\(running ?? app)/Contents/MacOS/Tuckaway\n".write(to: processes, atomically: true, encoding: .utf8)
        // Its pattern is pgrep's last argument, of the same kind as grep -E's.
        return try run(app: app, pgrep: "for pattern; do :; done\n/usr/bin/grep -qE -- \"$pattern\" \"\(processes.path)\"")
    }

    func testGivesUpAfterTenTriesAndStillCleansUp() throws {
        let result = try run(runningFromCall: 99)
        XCTAssertEqual(result.opens, 10)
        XCTAssertFalse(result.workFolderLeft)
    }
}

final class UpdaterSignatureTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("UpdaterSignatureTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // A minimal Tuckaway-shaped bundle, ad-hoc signed the way codesign -s - does
    // for anyone, so it passes codesign --verify.
    private func adHocApp(_ name: String) throws -> URL {
        let app = folder.appendingPathComponent("\(name).app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.brunoalumn.tuckaway", "CFBundleExecutable": "Tuckaway",
                                   "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent("Tuckaway").path)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: Updater.Tool.codesign)
        sign.arguments = ["--force", "--sign", "-", app.path]
        try sign.runToEnd()
        XCTAssertEqual(sign.terminationStatus, 0)
        return app
    }

    func testReleaseRequirementParses() {
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(Updater.releaseRequirement as CFString, [], &requirement), errSecSuccess)
    }

    // An ad-hoc running app used to accept any download that passed
    // codesign --verify, which an attacker's ad-hoc bundle does.
    func testAdHocRunningAppRefusesAnAdHocUpdate() throws {
        let running = try adHocApp("Running")
        let update = try adHocApp("Update")

        XCTAssertFalse(Updater.isSignedLikeThisApp(update, runningApp: running))
    }

    // Runs only where a release is installed (not on CI): an ad-hoc build still
    // accepts a real release, so updating a Debug build keeps working.
    func testAdHocRunningAppAcceptsARelease() throws {
        let release = URL(fileURLWithPath: "/Applications/Tuckaway.app")
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(release as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(Updater.releaseRequirement as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { throw XCTSkip("No release-signed Tuckaway in /Applications") }

        XCTAssertTrue(Updater.isSignedLikeThisApp(release, runningApp: try adHocApp("Running")))
    }
}
#endif
