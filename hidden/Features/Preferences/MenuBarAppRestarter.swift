//
//  MenuBarAppRestarter.swift
//  Tuckaway
//

import AppKit

// An app that owns a menu bar icon, as far as restarting it goes.
struct RestartableApp: Equatable {
    let name: String
    let bundleIdentifier: String
    let bundleURL: URL
    // The processes to wait for: an app that relaunches itself, or one launchd
    // keeps alive, is back under a new ID and counts as restarted.
    let processIdentifiers: [pid_t]
}

enum MenuBarAppRestartPlan {
    // The apps worth restarting for a new icon spacing: ones whose icons
    // Accessibility could read (an unreadable entry is a placeholder for an app
    // that didn't answer, not an icon), minus Tuckaway and macOS's own extras in
    // /System, which come back with the next login.
    static func apps(owning items: [MenuBarInventoryItem], running: [RestartableApp],
                     ownBundleIdentifier: String?) -> [RestartableApp] {
        let owners = Set(items.filter { !$0.isUnreadable }.compactMap(\.bundleIdentifier))
        return running.filter { app in
            owners.contains(app.bundleIdentifier)
                && app.bundleIdentifier != ownBundleIdentifier
                && !app.bundleURL.path.hasPrefix("/System/")
        }
    }
}

// Quits each app politely, waits for it to exit, and opens it again in the
// background. One that is still running at the deadline, say because it asks to
// save, is reported, and opened again if it quits soon after: its answer to
// Tuckaway's request may come late, and it would stay closed. The clock is
// injected, so tests drive it by hand instead of spinning the run loop.
final class MenuBarAppRestarter {
    struct Outcome: Equatable {
        var stillOpen: [RestartableApp] = []
        var notReopened: [RestartableApp] = []
    }

    static let pollInterval: TimeInterval = 0.25
    static let deadline: TimeInterval = 10
    static let lateInterval: TimeInterval = 1
    // From the report, which says so.
    static let lateDeadline: TimeInterval = 120
    static let openAttempts = 3

    private let terminate: (RestartableApp) -> Void
    private let isRunning: (RestartableApp) -> Bool
    private let open: (RestartableApp, @escaping (Bool) -> Void) -> Void
    private let after: (TimeInterval, @escaping () -> Void) -> Void
    private let now: () -> TimeInterval

    private var waiting: [RestartableApp] = []
    private var opening = 0
    private var notReopened: [RestartableApp] = []
    private var started: TimeInterval = 0
    private var reportedAt: TimeInterval?
    private var isStopped = false
    private var report: (Outcome) -> Void = { _ in }
    private static let all = NSHashTable<MenuBarAppRestarter>.weakObjects()
    // Set while Tuckaway waits to quit; there's nobody to report to then.
    private var whenDone: (() -> Void)?

    init(terminate: @escaping (RestartableApp) -> Void = MenuBarAppRestarter.terminateRunning,
         isRunning: @escaping (RestartableApp) -> Bool = MenuBarAppRestarter.isRunning,
         open: @escaping (RestartableApp, @escaping (Bool) -> Void) -> Void = MenuBarAppRestarter.openInBackground,
         after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
         },
         now: @escaping () -> TimeInterval = MenuBarAppRestarter.secondsWithSleep) {
        self.terminate = terminate
        self.isRunning = isRunning
        self.open = open
        self.after = after
        self.now = now
    }

    // Reports once, by the deadline; again only if an app can't be opened later.
    func restart(_ apps: [RestartableApp], report: @escaping (Outcome) -> Void) {
        self.report = report
        Self.all.add(self)
        // Logging out quits apps too, and none should come back then.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stopWaiting),
                                                          name: NSWorkspace.willPowerOffNotification, object: nil)
        // One the user has quit meanwhile isn't wanted back.
        waiting = apps.filter(isRunning)
        waiting.forEach(terminate)
        started = now()
        poll()
    }

    var isWaiting: Bool { !waiting.isEmpty }

    private var isUnfinished: Bool { reportedAt == nil && !isStopped }
    private static var isQuitting: Bool { all.allObjects.contains { $0.whenDone != nil } }

    // Before Tuckaway quits: the apps it told to quit would stay closed. Returns
    // whether there's something to wait for, which the report's deadline limits;
    // `quit` runs then. Asked a second time, it no longer waits.
    static func finishAll(then quit: @escaping () -> Void) -> Bool {
        let unfinished = all.allObjects.filter(\.isUnfinished)
        guard !unfinished.isEmpty, unfinished.allSatisfy({ $0.whenDone == nil }) else { return false }
        var left = unfinished.count
        for restarter in unfinished {
            restarter.whenDone = {
                left -= 1
                if left == 0 { quit() }
            }
        }
        return true
    }

    // Before another restart, which waits for these apps itself. This one keeps
    // waiting for the others, and opens those that quit just now.
    func handOver(_ apps: [RestartableApp]) {
        reopenExited()
        waiting.removeAll { app in apps.contains { $0.bundleIdentifier == app.bundleIdentifier } }
    }

    @objc func stopWaiting() {
        isStopped = true
        waiting = []
    }

    private func reopenExited() {
        let exited = waiting.filter { !isRunning($0) }
        waiting.removeAll(where: exited.contains)
        opening += exited.count
        exited.forEach { reopen($0, attempts: Self.openAttempts) }
    }

    private func poll() {
        reopenExited()
        reportIfDone(now() - started >= Self.deadline)
        let isOver = reportedAt.map { now() - $0 >= Self.lateDeadline } ?? false
        // An app that takes long to open doesn't hold up the report either.
        guard !waiting.isEmpty || reportedAt == nil, !isOver else {
            // Or a restart hours later would open one the user has quit since.
            waiting = []
            return
        }
        after(reportedAt == nil ? Self.pollInterval : Self.lateInterval) { [self] in poll() }
    }

    private func reopen(_ app: RestartableApp, attempts: Int) {
        guard !isStopped else {
            opening -= 1
            return reportIfDone(false)
        }
        open(app) { [self] opened in
            // During a logout nothing opens, and there's nobody to tell.
            let failed = !opened && !isStopped
            if failed, attempts > 1 {
                return after(Self.lateInterval) { [self] in reopen(app, attempts: attempts - 1) }
            }
            opening -= 1
            if reportedAt != nil {
                if failed, !Self.isQuitting { report(Outcome(notReopened: [app])) }
            } else {
                if failed { notReopened.append(app) }
                reportIfDone(false)
            }
        }
    }

    private func reportIfDone(_ isLate: Bool) {
        guard reportedAt == nil, isLate || (waiting.isEmpty && opening == 0) else { return }
        reportedAt = now()
        if let whenDone { return whenDone() }
        report(isStopped ? Outcome() : Outcome(stillOpen: waiting, notReopened: notReopened))
    }

    // Unlike the timers and `systemUptime`, this goes on while the Mac sleeps:
    // an app quit on purpose the next morning must stay closed.
    static func secondsWithSleep() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / TimeInterval(NSEC_PER_SEC)
    }

    // One entry per bundle, holding all of its processes.
    static func runningApps() -> [RestartableApp] {
        var order: [String] = []
        var byBundle: [String: (app: NSRunningApplication, pids: [pid_t])] = [:]
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let bundleIdentifier = app.bundleIdentifier, app.bundleURL != nil else { continue }
            if byBundle[bundleIdentifier] == nil { order.append(bundleIdentifier) }
            byBundle[bundleIdentifier, default: (app, [])].pids.append(app.processIdentifier)
        }
        return order.compactMap { bundleIdentifier in
            guard let entry = byBundle[bundleIdentifier], let bundleURL = entry.app.bundleURL else { return nil }
            return RestartableApp(name: entry.app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent,
                                  bundleIdentifier: bundleIdentifier, bundleURL: bundleURL,
                                  processIdentifiers: entry.pids)
        }
    }

    private static func instances(of app: RestartableApp) -> [NSRunningApplication] {
        app.processIdentifiers.compactMap(NSRunningApplication.init(processIdentifier:))
            // An ID can be handed to another app once this one is gone.
            .filter { !$0.isTerminated && $0.bundleIdentifier == app.bundleIdentifier }
    }

    static func terminateRunning(_ app: RestartableApp) {
        instances(of: app).forEach { _ = $0.terminate() }
    }

    static func isRunning(_ app: RestartableApp) -> Bool {
        !instances(of: app).isEmpty
    }

    static func openInBackground(_ app: RestartableApp, completion: @escaping (Bool) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        // An error is reported here, once, instead of by macOS on every attempt.
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: app.bundleURL, configuration: configuration) { _, error in
            if let error { NSLog("Restart: couldn't reopen \(app.bundleIdentifier): \(error.localizedDescription)") }
            DispatchQueue.main.async { completion(error == nil) }
        }
    }
}
