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
    var hasExternalDisplay = Self.hasExternalDisplay
    var isAccessibilityMissing = { Util.isAccessibilityPermissionMissing }

    // True while the pointer sits in any screen's menubar band: the strip above
    // visibleFrame. With "Automatically hide and show the menu bar" that strip
    // is empty even while the bar is shown, so then it's the menu bar's (or the
    // notch's) height, but only while the menu bar is actually visible: on a
    // full-screen Space the top of the app isn't the menu bar.
    private static func isMouseInMenuBar() -> Bool {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.contains { screen in
            let isShown = screen.frame.maxY - screen.visibleFrame.maxY >= 1 || NSMenu.menuBarVisible()
            let height = screen.menuBarHeight
            return isShown && mouse.x >= screen.frame.minX && mouse.x <= screen.frame.maxX
                && mouse.y >= screen.frame.maxY - height && mouse.y <= screen.frame.maxY
        }
    }

    // Any display that isn't the built-in one. Counting screens missed a
    // MacBook closed at a desk (one screen, the external one).
    private static func hasExternalDisplay() -> Bool {
        NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) == 0
        }
    }
}
