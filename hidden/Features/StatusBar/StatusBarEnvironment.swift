//
//  StatusBarEnvironment.swift
//  Tuckaway
//

import AppKit

// What StatusBarController needs from the system, so tests can build a real one
// without adding an arrow to the menu bar or waiting for timers. Its settings
// come from Preferences.store.
struct StatusBarEnvironment {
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
        Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in fire() }
    }
    var isMouseInMenuBar = Self.isMouseInMenuBar
    // Any mouse button held, anywhere: a click or drag is still in progress.
    var isMouseButtonDown = { NSEvent.pressedMouseButtons != 0 }
    var externalDisplays = Self.externalDisplays
    var isAccessibilityMissing = { Util.isAccessibilityPermissionMissing }
    // Clicking an icon for the user needs Accessibility with either engine.
    var canClickIcons = { AXIsProcessTrusted() }
    var click = Self.postClick
    var requestAccessibility = Util.requestAccessibilityPermission
    var mouseLocation = { NSEvent.mouseLocation }
    var currentEvent = { NSApp.currentEvent }
    var liveModifierFlags = { NSEvent.modifierFlags }
    // On the clock of NSEvent.timestamp.
    var uptime = { ProcessInfo.processInfo.systemUptime }
    // The row of hidden icons, a window of its own.
    var makeSeparateBar = { HiddenItemsBarPanelController() }
    // How long ago an app opened; nil when macOS doesn't say.
    var appAge: (NSRunningApplication) -> TimeInterval? = { $0.launchDate.map { -$0.timeIntervalSinceNow } }
    // Off in tests, whose panels would show on the developer's screen.
    var showsArrowLostNotice = true
    var arrowFrame: (NSStatusItem) -> CGRect? = { $0.button?.window?.frame }

    // Quartz and Accessibility share the top-left origin.
    private static func postClick(at point: CGPoint) {
        guard let mouseDown = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let mouseUp = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { return }
        mouseDown.post(tap: .cghidEventTap)
        mouseUp.post(tap: .cghidEventTap)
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
        Set(NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        }.filter { CGDisplayIsBuiltin($0) == 0 })
    }
}
