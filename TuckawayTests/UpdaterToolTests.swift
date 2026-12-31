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
                              whileAlertIsOpen()
                              return .alertSecondButtonReturn
                          }, bringForward: { [unowned self] in timesBroughtForward += 1 })
    }

    override func tearDown() {
        Preferences.store = Preferences.ownStore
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
