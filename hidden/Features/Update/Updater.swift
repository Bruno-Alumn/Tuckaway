//
//  Updater.swift
//  Tuckaway
//

#if HIDDENBAR_NATIVE_VISIBILITY
import AppKit
import CryptoKit
import Security

// Checks GitHub releases for a newer Tuckaway and installs it in place.
//
// Only the direct-download build has this: the App Store delivers its own
// updates, and its build is sandboxed without network access.
final class Updater {
    static let shared = Updater()

    static let latestReleaseURL = URL(string: "https://api.github.com/repos/Bruno-Alumn/Tuckaway/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/Bruno-Alumn/Tuckaway/releases/latest")!

    private static let checkInterval: TimeInterval = 24 * 60 * 60

    static var isSupported: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil
    }

    private var isBusy = false
    // A Check for Updates request that arrived while a check was running; that
    // check then reports its result as if the user had asked.
    private var userAskedDuringCheck = false
    private(set) var isChecking = false
    // Why the last check got nowhere, for Settings: a daily check that fails
    // says nothing, and a firewall can keep it failing for months.
    private(set) var lastFailure: CheckFailure?
    // A check started from the menu meanwhile would still be running when the
    // user picks Install, which then did nothing.
    private var isOffering = false
    private var openMessages = 0
    // The window of the update being installed, until it's done or cancelled.
    private(set) var installing: UpdateProgressWindowController?
    private var timer: Timer?

    // Replaced by tests, which have no network, may not show an alert or a
    // window, and must never replace the app they run in.
    private let fetch: (URLRequest, @escaping (Data?, URLResponse?, Error?) -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let present: (NSAlert) -> NSApplication.ModalResponse
    private let bringForward: () -> Void
    // Its Progress also cancels it.
    private let download: (URL, @escaping (URL?, URLResponse?, Error?) -> Void) -> Progress
    private let prepare: (URL, GitHubRelease.Asset, ReleaseVersion) throws -> URL
    private let showProgress: (UpdateProgressWindowController) -> Void
    private let swap: ((URL, URL) -> Void)?

    init(fetch: @escaping (URLRequest, @escaping (Data?, URLResponse?, Error?) -> Void) -> Void = {
             URLSession.shared.dataTask(with: $0, completionHandler: $1).resume()
         },
         deliver: @escaping (@escaping () -> Void) -> Void = RunLoop.afterMainQueue,
         present: @escaping (NSAlert) -> NSApplication.ModalResponse = {
             NSApp.activate(ignoringOtherApps: true)
             return $0.runModal()
         },
         bringForward: @escaping () -> Void = { NSApp.activate(ignoringOtherApps: true) },
         download: @escaping (URL, @escaping (URL?, URLResponse?, Error?) -> Void) -> Progress = {
             // Its own session: a cancelled update may still be unpacking in the
             // answer to this one, and would hold up the next check.
             let session = URLSession(configuration: .default)
             let task = session.downloadTask(with: $0, completionHandler: $1)
             task.resume()
             session.finishTasksAndInvalidate()
             return task.progress
         },
         prepare: @escaping (URL, GitHubRelease.Asset, ReleaseVersion) throws -> URL = {
             try Updater.prepare(download: $0, named: $1.name, expecting: $2, expectedSize: $1.size)
         },
         showProgress: @escaping (UpdateProgressWindowController) -> Void = {
             NSApp.activate(ignoringOtherApps: true)
             $0.window?.makeKeyAndOrderFront(nil)
         },
         swap: ((URL, URL) -> Void)? = nil) {
        self.fetch = fetch
        self.deliver = deliver
        self.present = present
        self.bringForward = bringForward
        self.download = download
        self.prepare = prepare
        self.showProgress = showProgress
        self.swap = swap
    }

    enum CheckFailure {
        case noConnection
        // GitHub's limit on requests, or something between here and there.
        case badAnswer

        var message: String {
            switch self {
            case .noConnection: return "Make sure you’re connected to the internet and no firewall is blocking Tuckaway, then try again.".localized
            case .badAnswer: return "GitHub didn’t answer as expected. Try again later.".localized
            }
        }
    }

    // MARK: - Scheduling

    // Called once at launch: checks shortly after startup when a day has
    // passed since the last check, then looks every hour whether one is due. A
    // check that failed is still due, so it's tried again then.
    func start() {
        guard Self.isSupported else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.checkIfDue()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            self?.checkIfDue()
        }
        // Lets macOS run it together with other work instead of waking for it.
        timer?.tolerance = 10 * 60
    }

    func checkIfDue() {
        guard Preferences.automaticallyChecksForUpdates else { return }
        // One that failed is tried again even if the day's check worked before it.
        guard lastFailure != nil || UpdateCheckSchedule.isDue(lastCheck: Preferences.lastUpdateCheck, now: Date(), interval: Self.checkInterval) else { return }
        check(userInitiated: false)
    }

    // MARK: - Checking

    @objc func checkForUpdates() {
        check(userInitiated: true)
    }

    private var currentVersion: ReleaseVersion {
        #if DEBUG
        // Lets a dev build exercise the install path against a real release.
        if let override = ProcessInfo.processInfo.environment["TUCKAWAY_UPDATE_CURRENT_VERSION"],
           let version = ReleaseVersion(override) {
            return version
        }
        #endif
        return ReleaseVersion(Bundle.main.releaseVersionNumber ?? "") ?? ReleaseVersion("0")!
    }

    func check(userInitiated: Bool) {
        guard Self.isSupported else {
            if userInitiated { NSWorkspace.shared.open(Self.releasesPageURL) }
            return
        }
        // The message still open may be behind other windows.
        if userInitiated && openMessages > 0 { bringForward() }
        guard !isBusy else {
            if userInitiated {
                if isChecking {
                    userAskedDuringCheck = true
                } else if let installing {
                    showProgress(installing)
                }
            }
            return
        }
        guard !isOffering else { return }
        isBusy = true
        isChecking = true
        userAskedDuringCheck = false
        NotificationCenter.default.post(name: .updateCheckChanged, object: self)

        let request = GitHubRelease.updateRequest(url: Self.latestReleaseURL,
                                                  currentVersion: Bundle.main.releaseVersionNumber ?? "0")

        fetch(request) { [weak self] data, response, error in
            let release: GitHubRelease?
            let failure: CheckFailure = response == nil ? .noConnection : .badAnswer
            if error == nil, (response as? HTTPURLResponse)?.statusCode == 200, let data {
                release = try? JSONDecoder().decode(GitHubRelease.self, from: data)
            } else {
                release = nil
            }
            self?.deliver {
                guard let self else { return }
                self.isBusy = false
                self.isChecking = false
                // Only a check that got an answer counts: one that ran before the
                // network was up shouldn't push the next one back a whole day.
                if release != nil {
                    Preferences.lastUpdateCheck = Date()
                }
                self.lastFailure = release == nil ? failure : nil
                NotificationCenter.default.post(name: .updateCheckChanged, object: self)
                // Before the message: another check can start while it's open.
                let userAsked = userInitiated || self.userAskedDuringCheck
                self.userAskedDuringCheck = false
                self.handle(release: release, userInitiated: userAsked)
            }
        }
    }

    private func handle(release: GitHubRelease?, userInitiated: Bool) {
        guard let release else {
            if userInitiated {
                showAlert(title: "Couldn’t check for updates".localized,
                          message: (lastFailure ?? .noConnection).message)
            }
            return
        }
        guard release.isUpdate(over: currentVersion), let version = release.version else {
            if userInitiated {
                showAlert(title: "You’re up to date".localized,
                          message: String(format: "Tuckaway %@ is the latest version.".localized, currentVersion.description))
            }
            return
        }
        if !userInitiated && Preferences.skippedUpdateVersion == version.description { return }
        offer(release, version: version)
    }

    private func offer(_ release: GitHubRelease, version: ReleaseVersion) {
        let alert = NSAlert()
        alert.messageText = String(format: "Tuckaway %@ is available".localized, version.description)
        alert.informativeText = String(format: "You have version %@.".localized, currentVersion.description)
        if !release.notes.isEmpty {
            alert.accessoryView = Self.notesView(release.notes)
        }
        let canInstall = release.appPackage != nil && installDestination != nil
        alert.addButton(withTitle: canInstall ? "Install and Relaunch".localized : "Download".localized)
        alert.addButton(withTitle: "Later".localized)
        alert.addButton(withTitle: "Skip This Version".localized)

        isOffering = true
        let choice = show(alert)
        isOffering = false
        switch choice {
        case .alertFirstButtonReturn:
            if canInstall, let asset = release.appPackage {
                install(asset, version: version, fallback: release.htmlURL)
            } else {
                NSWorkspace.shared.open(release.htmlURL)
            }
        case .alertThirdButtonReturn:
            Preferences.skippedUpdateVersion = version.description
        default:
            break
        }
    }

    // Tall enough for a short release; a longer one scrolls.
    private static func notesView(_ notes: [WhatsNew.Line]) -> NSView {
        let view = WhatsNewWindowController.notesView()
        view.scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        view.scroll.drawsBackground = true
        view.scroll.backgroundColor = .textBackgroundColor
        view.scroll.wantsLayer = true
        view.scroll.layer?.cornerRadius = 8
        view.scroll.layer?.masksToBounds = true
        let text = NSMutableAttributedString(attributedString: WhatsNewWindowController.attributedText(notes))
        // The last line's break would leave a gap below it.
        text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
        view.text.textStorage?.setAttributedString(text)
        view.text.frame.size.width = view.scroll.contentSize.width
        if let layout = view.text.layoutManager, let container = view.text.textContainer {
            layout.ensureLayout(for: container)
            let height = layout.usedRect(for: container).height + 2 * view.text.textContainerInset.height
            view.scroll.frame.size.height = min(height, 200)
        }
        return view.scroll
    }

    // MARK: - Installing

    // The running bundle, when it can be replaced in place. A translocated or
    // read-only copy cannot, so the release page is opened instead.
    private var installDestination: URL? {
        Self.isReplaceable(Bundle.main.bundleURL) ? Bundle.main.bundleURL : nil
    }

    // Moving a folder elsewhere takes access to that folder too, which a copy that
    // another account installed doesn't give.
    static func isReplaceable(_ bundleURL: URL) -> Bool {
        !bundleURL.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: bundleURL.path)
    }

    private func install(_ asset: GitHubRelease.Asset, version: ReleaseVersion, fallback: URL) {
        guard !isBusy, let destination = installDestination else { return }
        isBusy = true

        var progress: Progress?
        let window = UpdateProgressWindowController(version: version.description) { [weak self] in
            self?.cancelInstall()
            progress?.cancel()
        }
        installing = window
        showProgress(window)

        let started = download(asset.browserDownloadURL) { [weak self, prepare] location, response, error in
            let result: Result<URL, UpdateError>
            if let location, error == nil, (response as? HTTPURLResponse)?.statusCode == 200 {
                UpdateProgressWindowController.onMain {
                    if self?.installing === window { window.showInstalling() }
                }
                result = Result { try prepare(location, asset, version) }
                    .mapError { $0 as? UpdateError ?? .invalidArchive }
            } else {
                result = .failure(.downloadFailed)
            }
            // Waits for an open alert: one with a Cancel button keeps the app from
            // quitting, and the update would be in place without a relaunch.
            let finish = { [weak self] in
                guard let self, self.installing === window else {
                    // Cancelled. Nothing was replaced yet, so only the copy goes.
                    if case .success(let newApp) = result { Self.discard(newApp) }
                    return
                }
                self.cancelInstall()
                switch result {
                case .success(let newApp):
                    if let swap = self.swap { return swap(destination, newApp) }
                    self.replace(destination, with: newApp, fallback: fallback)
                case .failure(let error):
                    self.showInstallFailure(error, fallback: fallback)
                }
            }
            if let deliver = self?.deliver { deliver(finish) } else { finish() }
        }
        progress = started
        window.follow(started)
    }

    // The download may still be stopping, or its copy being checked; what
    // comes of it is thrown away.
    private func cancelInstall() {
        installing?.close()
        installing = nil
        isBusy = false
    }

    enum UpdateError: Error {
        case downloadFailed
        case invalidArchive
        case wrongApp
        case invalidSignature
        case replaceFailed
    }

    // The tools the installer runs. diskutil is in /usr/sbin, not /usr/bin:
    // a wrong path fails the same way as a broken download, so a test checks
    // that each one exists.
    enum Tool {
        static let diskutil = "/usr/sbin/diskutil"
        static let hdiutil = "/usr/bin/hdiutil"
        static let ditto = "/usr/bin/ditto"
        static let codesign = "/usr/bin/codesign"
        static let xattr = "/usr/bin/xattr"
        static let open = "/usr/bin/open"
        static let pgrep = "/usr/bin/pgrep"
        static let all = [diskutil, hdiutil, ditto, codesign, xattr, open, pgrep]
    }

    // Run by /bin/sh once the new copy is in place. Arguments: the old
    // process, the app, the folder to delete, the open and pgrep tools, and
    // how long to wait before each try and after each open.
    //
    // One `open` straight after the old process exited didn't relaunch the
    // 1.3.1 → 1.6.0 update on macOS 27.2 (it had worked from 1.3.0), and no
    // new process ever started. So it tries again until the app is running,
    // which also covers a new copy that quits because it still saw the old
    // one in the list of running apps. Another user's copy doesn't count.
    static let relaunchScript = #"""
        while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
        pattern=$(printf '%s' "$2" | /usr/bin/sed 's/[][\.*^$(){}?+|]/\\&/g')
        attempt=0
        while [ "$attempt" -lt 10 ]; do
            attempt=$((attempt + 1))
            /bin/sleep "$6"
            "$4" "$2" && /bin/sleep "$7"
            "$5" -U "$(/usr/bin/id -u)" -qf "$pattern/Contents/MacOS/" && break
        done
        /bin/rm -rf "$3"
        """#

    private static let workDirectoryPrefix = "TuckawayUpdate-"

    // Copies the app out of the disk image (or zip) and checks it is a signed
    // Tuckaway of the advertised version before anything on disk is touched.
    // Everything lives in one work folder, deleted again if anything fails.
    private static func prepare(download: URL, named name: String, expecting version: ReleaseVersion,
                                expectedSize: Int) throws -> URL {
        let fileManager = FileManager.default
        let attributes = try fileManager.attributesOfItem(atPath: download.path)
        let actualSize = (attributes[.size] as? NSNumber)?.intValue ?? -1
        guard GitHubRelease.Asset.isCompleteDownload(size: actualSize, expected: expectedSize) else {
            throw UpdateError.invalidArchive
        }
        let workDirectory = fileManager.temporaryDirectory.appendingPathComponent(workDirectoryPrefix + UUID().uuidString)
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        do {
            return try unpack(download: download, named: name, expecting: version, in: workDirectory)
        } catch {
            try? fileManager.removeItem(at: workDirectory)
            throw error
        }
    }

    // The folder `prepare` made for `app`, when it is one: it's deleted later.
    private static func workDirectory(of app: URL) -> URL? {
        // app is <work folder>/extracted/Tuckaway.app.
        let folder = app.deletingLastPathComponent().deletingLastPathComponent()
        let isOurs = folder.lastPathComponent.hasPrefix(workDirectoryPrefix)
            && folder.deletingLastPathComponent().resolvingSymlinksInPath().path
                == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        return isOurs ? folder : nil
    }

    private static func discard(_ app: URL) {
        if let folder = workDirectory(of: app) { try? FileManager.default.removeItem(at: folder) }
    }

    private static func unpack(download: URL, named name: String, expecting version: ReleaseVersion, in workDirectory: URL) throws -> URL {
        let fileManager = FileManager.default
        let isDiskImage = name.lowercased().hasSuffix(".dmg")
        let package = workDirectory.appendingPathComponent(isDiskImage ? "update.dmg" : "update.zip")
        try fileManager.moveItem(at: download, to: package)

        let extracted = workDirectory.appendingPathComponent("extracted")
        if isDiskImage {
            let mountPoint = workDirectory.appendingPathComponent("mount")
            // The detach has to be deferred from this scope, not from inside the
            // `if #available` branches, or it runs before the app is copied out.
            // `diskutil image` has no detach; ejecting the mount point detaches
            // the image (a plain unmount would leave it attached).
            let attached: Bool
            let detach: (String, [String])
            if #available(macOS 27.0, *) {
                attached = run(Tool.diskutil, ["image", "attach", package.path, "--readOnly", "--nobrowse", "--mountPoint", mountPoint.path])
                detach = (Tool.diskutil, ["eject", mountPoint.path])
            } else {
                attached = run(Tool.hdiutil, ["attach", package.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path])
                detach = (Tool.hdiutil, ["detach", mountPoint.path, "-force"])
            }
            guard attached else { throw UpdateError.invalidArchive }
            defer { run(detach.0, detach.1) }
            let mounted = (try? fileManager.contentsOfDirectory(at: mountPoint, includingPropertiesForKeys: nil)) ?? []
            guard let mountedApp = mounted.first(where: { $0.pathExtension == "app" }),
                  run(Tool.ditto, [mountedApp.path, extracted.appendingPathComponent(mountedApp.lastPathComponent).path])
            else { throw UpdateError.invalidArchive }
        } else {
            guard run(Tool.ditto, ["-x", "-k", package.path, extracted.path]) else { throw UpdateError.invalidArchive }
        }

        let candidates = (try? fileManager.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)) ?? []
        guard let app = candidates.first(where: { $0.pathExtension == "app" }),
              let bundle = Bundle(url: app)
        else { throw UpdateError.invalidArchive }

        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              let bundleVersion = ReleaseVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
              bundleVersion == version
        else { throw UpdateError.wrongApp }

        guard run(Tool.codesign, ["--verify", "--deep", "--strict", app.path]),
              isSignedLikeThisApp(app)
        else { throw UpdateError.invalidSignature }
        _ = run(Tool.xattr, ["-dr", "com.apple.quarantine", app.path])
        return app
    }

    // The identity of every release: the Tuckaway Release Signing certificate
    // (1.2 on) or the maintainer's Developer ID (team 22R95V8NA5). Releases are
    // signed with this as their designated requirement (scripts/package-dmg.sh
    // reads it from here), so an installed release accepts an update signed
    // either way. Permissions granted under 1.9.0 or earlier still don't carry
    // over to a Developer ID build (see resetStaleGrantsAfterSigningChange).
    // See docs/RUNBOOK.md, Release signing.
    static let releaseRequirement = #"identifier "com.brunoalumn.tuckaway" and (certificate root = H"0105a9f1aad750cf7de24f2c5fbe2ed2483780e8" or (anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "22R95V8NA5"))"#

    // Whether `app` satisfies the running app's designated requirement: same
    // bundle ID, signed by the same certificate. That keeps a tampered or
    // re-signed download out, and is the same identity macOS uses to keep
    // Tuckaway's permissions across updates. An ad-hoc signed running app (a
    // Debug build, a CI package, a build from source) has no certificate of its
    // own; codesign --verify alone would pass any ad-hoc download, so it holds
    // the update to the release certificate instead.
    static func isSignedLikeThisApp(_ app: URL, runningApp: URL = Bundle.main.bundleURL) -> Bool {
        var runningCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(runningApp as CFURL, [], &runningCode) == errSecSuccess,
              let runningCode
        else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(runningCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let information = information as? [String: Any]
        else { return false }
        let flags = (information[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let isAdHoc = flags & SecCodeSignatureFlags.adhoc.rawValue != 0

        var requirement: SecRequirement?
        var updateCode: SecStaticCode?
        let gotRequirement = isAdHoc
            ? SecRequirementCreateWithString(releaseRequirement as CFString, [], &requirement)
            : SecCodeCopyDesignatedRequirement(runningCode, [], &requirement)
        guard gotRequirement == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &updateCode) == errSecSuccess,
              let updateCode
        else { return false }
        return SecStaticCodeCheckValidity(updateCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
    }

    // MARK: - Signing changes

    // Called at launch, before anything asks for Accessibility. When this build
    // is signed with a different certificate than the last one that ran (the
    // move to Developer ID), clears Tuckaway's own Accessibility and Screen
    // Recording entries if they no longer work, so macOS asks again instead of
    // showing a switch that's on but does nothing. tccutil needs no admin rights
    // to reset the app's own entries. See StaleGrantReset.
    static func resetStaleGrantsAfterSigningChange() {
        guard isSupported, let bundleID = Bundle.main.bundleIdentifier else { return }
        let defaults = UserDefaults.standard
        let certificate = signingCertificate()
        let recorded = defaults.string(forKey: UserDefaults.Key.lastSigningCertificate)
        let developerID = isDeveloperIDSigned()
        var resetAccessibility = false
        for (service, isGranted) in [("Accessibility", AXIsProcessTrusted()),
                                     ("ScreenCapture", CGPreflightScreenCaptureAccess())]
        where StaleGrantReset.shouldReset(isGranted: isGranted, certificate: certificate,
                                          recordedCertificate: recorded, isDeveloperID: developerID) {
            let reset = run("/usr/bin/tccutil", ["reset", service, bundleID])
            NSLog("Updater: signing certificate changed, reset %@: %@", service, reset ? "yes" : "failed")
            if service == "Accessibility" && reset { resetAccessibility = true }
        }
        if let certificate { defaults.set(certificate, forKey: UserDefaults.Key.lastSigningCertificate) }
        if resetAccessibility && MenuBarEngineFactory.usesNativeVisibility {
            Util.requestAccessibilityPermission()
        }
    }

    // SHA-256 of the running app's leaf signing certificate, or nil for an
    // ad-hoc build, which has none.
    private static func signingCertificate() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let certificates = (information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first
        else { return nil }
        let data = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func isDeveloperIDSigned() -> Bool {
        var code: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13]" as CFString, [], &requirement) == errSecSuccess,
              let requirement
        else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    // Swaps the bundles (macOS lets a running app's bundle be moved), then
    // relaunches from a shell that waits for this process to exit first and
    // deletes the work folder (download, unpacked copy and the old app).
    private func replace(_ destination: URL, with newApp: URL, fallback: URL) {
        let fileManager = FileManager.default
        let isOurWorkDirectory = Self.workDirectory(of: newApp) != nil
        let workDirectory = newApp.deletingLastPathComponent().deletingLastPathComponent()
        let backup = workDirectory.appendingPathComponent("Previous.app")
        // Measured before anything moves: afterwards the running app's own path
        // is the one being checked, and would always match itself.
        let installedExecutableSize = Bundle.main.executableURL.flatMap {
            try? fileManager.attributesOfItem(atPath: $0.path)[.size] as? Int
        }
        do {
            try fileManager.moveItem(at: destination, to: backup)
            do {
                try fileManager.moveItem(at: newApp, to: destination)
            } catch {
                try? fileManager.moveItem(at: backup, to: destination)
                throw error
            }
        } catch {
            if isOurWorkDirectory {
                UpdateReplacementCleanup.discardWorkDirectory(workDirectory, destination: destination, backup: backup,
                                                              bundleIdentifier: Bundle.main.bundleIdentifier,
                                                              version: Bundle.main.releaseVersionNumber,
                                                              expectedExecutableSize: installedExecutableSize)
            }
            showInstallFailure(.replaceFailed, fallback: fallback)
            return
        }

        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = [
            "-c", Self.relaunchScript,
            "tuckaway-relaunch",
            String(ProcessInfo.processInfo.processIdentifier),
            destination.path,
            // Only ever a folder this updater created in the temporary directory.
            isOurWorkDirectory ? workDirectory.path : backup.path,
            Tool.open,
            Tool.pgrep,
            "0.5",
            "1.5"
        ]
        do {
            try relaunch.run()
        } catch {
            if isOurWorkDirectory { try? fileManager.removeItem(at: workDirectory) }
            showAlert(title: "Update installed".localized,
                      message: "Quit and reopen Tuckaway to finish updating.".localized)
            return
        }
        NSApp.terminate(nil)
    }

    private func showInstallFailure(_ error: UpdateError, fallback: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The update couldn’t be installed".localized
        switch error {
        case .downloadFailed:
            alert.informativeText = "The download didn’t finish. You can download the update from GitHub instead.".localized
        case .invalidArchive, .wrongApp, .invalidSignature:
            alert.informativeText = "The downloaded file didn’t contain a valid copy of Tuckaway, so nothing was changed. You can download the update from GitHub instead.".localized
        case .replaceFailed:
            alert.informativeText = "Tuckaway couldn’t replace itself in its current folder. You can download the update from GitHub instead.".localized
        }
        alert.addButton(withTitle: "Open Release Page".localized)
        alert.addButton(withTitle: "Cancel".localized)
        if show(alert) == .alertFirstButtonReturn {
            NSWorkspace.shared.open(fallback)
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        _ = show(alert)
    }

    private func show(_ alert: NSAlert) -> NSApplication.ModalResponse {
        openMessages += 1
        defer { openMessages -= 1 }
        return present(alert)
    }
}
#endif
