//
//  ActivityReveal.swift
//  Tuckaway
//

import AppKit
import ApplicationServices

// What an icon looks like to Accessibility. Hidden icons stay in the tree on
// macOS 27 (measured on 27.2), so a change of width or text (a timer, a count,
// a status in the tooltip) shows without Screen Recording. A change to the
// picture alone doesn't.
struct ActivitySignature: Equatable {
    let width: Int
    let text: String
}

struct ActivityTracker {
    private(set) var baseline: [String: [ActivitySignature]] = [:]

    // The apps whose icons changed since the last read. An app read for the
    // first time, or again after it was revealed (it isn't watched meanwhile),
    // only sets its baseline, so showing and hiding it can't set it off.
    mutating func changes(in current: [String: [ActivitySignature]]) -> Set<String> {
        let changed = current.filter { bundle, signatures in
            baseline[bundle].map { $0 != signatures } ?? false
        }
        baseline = current
        return Set(changed.keys)
    }

    mutating func reset() {
        baseline = [:]
    }
}

// The versions of apps seen launching, to notice one that updated (#28).
struct AppVersions: Equatable {
    var known: [String: String] = [:]

    // Records the version; true when the app was seen before with another one.
    // An app seen for the first time is only recorded.
    mutating func launched(_ bundle: String, version: String) -> Bool {
        defer { known[bundle] = version }
        return known[bundle].map { $0 != version } ?? false
    }

    // "1.2 (45)", from an app's Info.plist; nil when it has neither.
    static func version(of info: [String: Any]?) -> String? {
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        guard short != nil || build != nil else { return nil }
        return "\(short ?? "") (\(build ?? ""))"
    }
}

// Reveals hidden icons that change, for a few seconds each, while collapsed.
// The clock and the reader are injected so tests drive them by hand.
final class ActivityRevealMonitor {
    static let pollInterval: TimeInterval = 2
    static let revealDuration: TimeInterval = 8
    static let updateRevealDuration: TimeInterval = 30
    // macOS's own items are hidden through MenuBarAgent's allow-list, not by app.
    static let ignoredOwners: Set<String> = ["com.apple.MenuBarAgent", MenuBarItemNaming.systemExtraOwner]

    private let read: (Set<String>, @escaping ([String: [ActivitySignature]]) -> Void) -> Void
    private let now: () -> Date
    private var tracker = ActivityTracker()
    private var revealedUntil: [String: Date] = [:]
    // Kept while another app opening interrupts the reveal.
    private var updatedUntil: [String: Date] = [:]
    private var isReading = false
    // Goes up when watching stops, so a read still running then is dropped.
    private var session = 0

    var isRevealing: Bool { !revealedUntil.isEmpty }

    init(read: @escaping (Set<String>, @escaping ([String: [ActivitySignature]]) -> Void) -> Void = ActivityRevealMonitor.readInBackground,
         now: @escaping () -> Date = Date.init) {
        self.read = read
        self.now = now
    }

    // One poll. `watching` is nil while expanded (or the option is off): every
    // reveal ends and the baseline is dropped, so expanding doesn't count as a
    // change. `reveal` gets the full set of apps to show.
    func tick(watching: Set<String>?, reveal: @escaping (Set<String>) -> Void) {
        guard let watching else {
            tracker.reset()
            session += 1
            isReading = false
            if !revealedUntil.isEmpty {
                revealedUntil = [:]
                reveal([])
            }
            return
        }
        let expired = revealedUntil.filter { $0.value <= now() }
        if !expired.isEmpty {
            expired.keys.forEach { revealedUntil[$0] = nil }
            reveal(Set(revealedUntil.keys))
        }
        // Only updated apps are being shown (the activity option is off).
        guard !watching.isEmpty else { return tracker.reset() }
        guard !isReading else { return }
        isReading = true
        let session = self.session
        read(watching.subtracting(Self.ignoredOwners)) { [weak self] signatures in
            guard let self, session == self.session else { return }
            self.isReading = false
            let changed = self.tracker.changes(in: signatures)
            guard !changed.isEmpty else { return }
            let until = self.now().addingTimeInterval(Self.revealDuration)
            changed.forEach { self.revealedUntil[$0] = until }
            reveal(Set(self.revealedUntil.keys))
        }
    }

    // Apps that just updated show like changed icons, for longer, from when the
    // bar next hides: opening an app opens a hidden bar for a moment.
    func updated(_ bundles: [String]) {
        bundles.forEach { updatedUntil[$0] = .distantFuture }
    }

    // The bar is hidden (again). Returns every app to show now, or nil when no
    // updated one has time left. The next tick ends it on time.
    func barDidHide() -> Set<String>? {
        for (bundle, until) in updatedUntil {
            updatedUntil[bundle] = until == .distantFuture ? now().addingTimeInterval(Self.updateRevealDuration) : until > now() ? until : nil
        }
        guard !updatedUntil.isEmpty else { return nil }
        revealedUntil.merge(updatedUntil) { max($0, $1) }
        return Set(revealedUntil.keys)
    }

    // The user opened the bar and can see them, or turned the option off.
    func forgetUpdated() {
        updatedUntil = [:]
    }

    // Accessibility can block on a busy app, so the read happens off the main
    // thread with a short timeout per app.
    static func readInBackground(_ bundles: Set<String>, completion: @escaping ([String: [ActivitySignature]]) -> Void) {
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            app.bundleIdentifier.map(bundles.contains) ?? false
        }.map { ($0.bundleIdentifier!, $0.processIdentifier) }
        DispatchQueue.global(qos: .utility).async {
            let signatures = signatures(read: { readAll(apps) }, isMenuBarShowing: {
                // Tuckaway's own icon is always there while the menu bar is.
                readSignatures(pid: ProcessInfo.processInfo.processIdentifier)?.isEmpty == false
            })
            DispatchQueue.main.async { completion(signatures) }
        }
    }

    private static func readAll(_ apps: [(String, pid_t)]) -> [(bundle: String, signatures: [ActivitySignature]?)] {
        // One slow app shouldn't hold up the rest; results keep the original
        // order so an app with several processes keeps its order.
        var perApp = [[ActivitySignature]?](repeating: nil, count: apps.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let read = readSignatures(pid: apps[index].1)
            lock.lock()
            perApp[index] = read
            lock.unlock()
        }
        return zip(apps, perApp).map { ($0.0, $1) }
    }

    // On a full-screen Space macOS lists no icons for any app. That isn't every
    // icon going away, and leaving it isn't every icon changing, so then nothing
    // was read. With the menu bar showing, the icons really are gone (often the
    // only one watched). Read again to be sure: the Space may have been left
    // between the two answers.
    static func signatures(read: () -> [(bundle: String, signatures: [ActivitySignature]?)],
                           isMenuBarShowing: () -> Bool) -> [String: [ActivitySignature]] {
        let first = merged(read())
        guard !first.isEmpty, first.values.allSatisfy(\.isEmpty) else { return first }
        return isMenuBarShowing() ? merged(read()) : [:]
    }

    // An app that didn't answer in time is left out, so it starts over with a
    // new baseline. Reported as having no icons, a busy app looked changed when
    // it stopped answering and again when it resumed, and its icon popped up.
    static func merged(_ reads: [(bundle: String, signatures: [ActivitySignature]?)]) -> [String: [ActivitySignature]] {
        let unread = Set(reads.filter { $0.signatures == nil }.map(\.bundle))
        var merged: [String: [ActivitySignature]] = [:]
        for read in reads where !unread.contains(read.bundle) {
            merged[read.bundle, default: []] += read.signatures ?? []
        }
        return merged
    }

    // Nil when the app didn't answer; empty when it says it has no icons.
    private static func readSignatures(pid: pid_t) -> [ActivitySignature]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var barValue: CFTypeRef?
        let barError = AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &barValue)
        if barError == .noValue || barError == .attributeUnsupported { return [] }
        guard barError == .success, let barValue, CFGetTypeID(barValue) == AXUIElementGetTypeID() else { return nil }
        let bar = barValue as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, 0.25)
        var itemsValue: CFTypeRef?
        let itemsError = AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &itemsValue)
        if itemsError == .noValue || itemsError == .attributeUnsupported { return [] }
        guard itemsError == .success, let items = itemsValue as? [AXUIElement] else { return nil }
        // One Accessibility round trip per item instead of one per attribute.
        let names = [kAXSizeAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute] as CFArray
        var signatures: [ActivitySignature] = []
        for item in items {
            AXUIElementSetMessagingTimeout(item, 0.25)
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(item, names, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success
            else { return nil }
            let values = ((raw as? [AnyObject]) ?? []).map(usable)
            let padded = values + Array(repeating: nil, count: max(0, 5 - values.count))
            signatures.append(signature(size: padded[0], texts: Array(padded[1..<5])))
        }
        return signatures
    }

    // A failed attribute comes back in place as an AXValue holding an error.
    private static func usable(_ value: AnyObject) -> CFTypeRef? {
        if value is NSNull { return nil }
        if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { return nil }
        return value
    }

    static func signature(size sizeValue: CFTypeRef?, texts: [CFTypeRef?]) -> ActivitySignature {
        var size = CGSize.zero
        if let sizeValue, CFGetTypeID(sizeValue) == AXValueGetTypeID(), AXValueGetType(sizeValue as! AXValue) == .cgSize {
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        }
        let text = texts.map { $0.map { "\($0)" } ?? "" }.joined(separator: "\u{1F}")
        return ActivitySignature(width: Int(size.width.rounded()), text: text)
    }
}
