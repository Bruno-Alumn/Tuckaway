//
//  StatusBarEnvironment.swift
//  Tuckaway
//

import AppKit

// What Accessibility finds at a point, so click-through overlays don't count.
struct AccessibilityHit {
    let app: pid_t?
    let role: String?

    // An answer later than this is about a click the user has moved on from.
    static let maxAge: TimeInterval = 1
    private static let queue = DispatchQueue(label: "com.brunoalumn.tuckaway.hit-test", qos: .userInitiated)

    // Off the main thread: the app under the point has to answer, and one that
    // hangs would freeze Tuckaway with it for seconds. A shorter timeout on the
    // system-wide element would apply to every call Tuckaway makes.
    static func test(at point: CGPoint, completion: @escaping (AccessibilityHit?) -> Void) {
        run(on: queue, now: { ProcessInfo.processInfo.systemUptime }, read: { read(at: point) },
            deliver: { DispatchQueue.main.async(execute: $0) }, completion: completion)
    }

    // What waited behind an app that hangs isn't asked any more.
    static func run(on queue: DispatchQueue, now: @escaping () -> TimeInterval, read: @escaping () -> AccessibilityHit?,
                    deliver: @escaping (@escaping () -> Void) -> Void, completion: @escaping (AccessibilityHit?) -> Void) {
        let start = now()
        let isInTime = { now() - start < maxAge }
        queue.async {
            let hit = isInTime() ? read() : nil
            deliver { completion(isInTime() ? hit : nil) }
        }
    }

    // Waits for the app there. `point` in Accessibility coordinates.
    private static func read(at point: CGPoint) -> AccessibilityHit? {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success,
              let element else { return nil }
        var pid: pid_t = 0
        let app = AXUIElementGetPid(element, &pid) == .success ? pid : nil
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        return AccessibilityHit(app: app, role: role as? String)
    }
}

// What StatusBarController needs from the system, so tests can build a real one
// without adding an arrow to the menu bar or waiting for timers. Its settings
// come from Preferences.store.
struct StatusBarEnvironment {
    // What places the menu bar's icons on a display. macOS also announces changes
    // that don't, such as the brightness range or the Dock.
    struct ScreenLayout: Equatable {
        var id: CGDirectDisplayID?
        var frame: CGRect
        var notchHeight: CGFloat = 0
    }

    var statusBar = NSStatusBar.system
    // macOS saves item positions under these names in the app's own settings,
    // which the tests share with the copy the developer uses.
    var autosavePrefix = ""
    var makeEngine: (MenuBarItemProvider) -> MenuBarEngine = { MenuBarEngineFactory.make(items: $0) }
    // Runs delayed work, unless it's cancelled first.
    var after: (TimeInterval, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }
    var autoCollapseTimer: (TimeInterval, @escaping () -> Void) -> Timer = { delay, fire in
        Timer.scheduledAlsoDuringAlerts(withTimeInterval: delay, repeats: false) { _ in fire() }
    }
    var isMouseInMenuBar = Self.isMouseInMenuBar
    // Any mouse button held, anywhere: a click or drag is still in progress.
    var isMouseButtonDown = { NSEvent.pressedMouseButtons != 0 }
    var externalDisplays = Self.externalDisplays
    var screenLayout = { NSScreen.screens.map(ScreenLayout.init) }
    var showPreferences: () -> Void = { Util.showPrefWindow() }
    var isAccessibilityMissing = { Util.isAccessibilityPermissionMissing }
    // Clicking an icon for the user needs Accessibility with either engine.
    var canClickIcons = { AXIsProcessTrusted() }
    var click = Self.postClick
    var requestAccessibility = Util.requestAccessibilityPermission
    var mouseLocation = { NSEvent.mouseLocation }
    // Called on the main queue; nil when nothing answered in time to act on it.
    var hitTest: (CGPoint, @escaping (AccessibilityHit?) -> Void) -> Void = AccessibilityHit.test
    var frontmostApp: () -> (pid: pid_t, isRegular: Bool)? = {
        NSWorkspace.shared.frontmostApplication.map { ($0.processIdentifier, $0.activationPolicy == .regular) }
    }
    var currentEvent = { NSApp.currentEvent }
    var addGlobalMonitor = LiveInput.addGlobalMonitor
    var addLocalMonitor = LiveInput.addLocalMonitor
    var removeMonitor: (Any) -> Void = { NSEvent.removeMonitor($0) }
    var observeClicks: (NSEvent.EventType, @escaping () -> Void) -> ClickObserving = { ClickObserver($0, handler: $1) }
    var liveModifierFlags = { NSEvent.modifierFlags }
    // On the clock of NSEvent.timestamp.
    var uptime = { ProcessInfo.processInfo.systemUptime }
    // The row of hidden icons, a window of its own.
    var makeSeparateBar = { HiddenItemsBarPanelController() }
    // The picture over the bar while that row is made.
    var makeFreeze = { HiddenItemsBarFreezeController() }
    // What covers the menu bar while the row is made, before macOS 27.
    var makeCaptureShield = { HiddenItemsBarCaptureShieldController() }
    var canCaptureScreen = { CGPreflightScreenCaptureAccess() }
    // Stands in for the pictures of the hidden icons, before macOS 27.
    var hiddenItemsCapture: (() -> HiddenItemsBarCapture?)?
    // A picture of part of a display's menu bar, with or without Tuckaway's own
    // windows, from macOS 27 on.
    var captureStrip: (CGRect, MenuBarDisplay, Bool, @escaping (CGImage?, CGFloat) -> Void) -> Void = { strip, display, excludingOwnWindows, completion in
        guard #available(macOS 14.0, *) else { return completion(nil, 1) }
        MenuBarStripCapture.image(of: strip, on: display, excludingOwnWindows: excludingOwnWindows, completion: completion)
    }
    var makeIconSearch = { HiddenIconSearchController() }
    // How long ago an app opened; nil when macOS doesn't say.
    var appAge: (NSRunningApplication) -> TimeInterval? = { $0.launchDate.map { -$0.timeIntervalSinceNow } }
    var makeArrowNotice = { ArrowLostNoticeController() }
    var beep = { NSSound.beep() }
    var arrowFrame: (NSStatusItem) -> CGRect? = { $0.button?.window?.frame }

    // Quartz and Accessibility share the top-left origin.
    private static func postClick(at point: CGPoint) {
        guard let mouseDown = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let mouseUp = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { return }
        LiveInput.post(mouseDown)
        LiveInput.post(mouseUp)
    }

    // True while the pointer sits in the band of any menu bar: the strip above
    // visibleFrame. With "Automatically hide and show the menu bar" that strip
    // is empty even while the bar is shown, so then it's the menu bar's (or the
    // notch's) height, but only while the menu bar is actually visible: on a
    // full-screen Space the top of the app isn't the menu bar.
    private static func isMouseInMenuBar() -> Bool {
        let mouse = NSEvent.mouseLocation
        return NSScreen.withMenuBar.contains { screen in
            let isShown = screen.frame.maxY - screen.visibleFrame.maxY >= 1 || NSMenu.menuBarVisible()
            let height = screen.menuBarHeight
            return isShown && mouse.x >= screen.frame.minX && mouse.x <= screen.frame.maxX
                && mouse.y >= screen.frame.maxY - height && mouse.y <= screen.frame.maxY
        }
    }

    // Every display that isn't the built-in one. Counting screens missed a
    // MacBook closed at a desk (one screen, the external one).
    private static func externalDisplays() -> Set<CGDirectDisplayID> {
        Set(NSScreen.screens.compactMap(\.displayID).filter { CGDisplayIsBuiltin($0) == 0 })
    }
}

extension StatusBarEnvironment.ScreenLayout {
    init(_ screen: NSScreen) {
        self.init(id: screen.displayID, frame: screen.frame, notchHeight: screen.safeAreaInsets.top)
    }
}
