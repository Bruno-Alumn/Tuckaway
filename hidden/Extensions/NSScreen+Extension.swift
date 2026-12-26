//
//  NSScreen+Extension.swift
//  Tuckaway
//

import AppKit

extension NSScreen {
    static var withMenuBar: [NSScreen] {
        MenuBarCoordinateSpace.screensWithMenuBar(screens, haveSeparateSpaces: screensHaveSeparateSpaces)
    }

    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var menuBarHeight: CGFloat {
        MenuBarCoordinateSpace.menuBarHeight(screenMaxY: frame.maxY, visibleMaxY: visibleFrame.maxY,
                                             notchHeight: safeAreaInsets.top,
                                             standardHeight: NSStatusBar.system.thickness)
    }

    // Where a panel hanging from the menu bar starts. Not the visible frame's
    // top, which is the top of the screen while the menu bar hides itself.
    var menuBarBottom: CGFloat {
        frame.maxY - menuBarHeight
    }
}

extension NSPanel {
    func place(below arrow: CGRect, on screen: NSScreen) {
        contentView?.layoutSubtreeIfNeeded()
        let size = contentView?.fittingSize ?? frame.size
        setFrame(MenuBarCoordinateSpace.panelFrame(size: size, below: arrow, screen: screen.frame, menuBarBottom: screen.menuBarBottom),
                 display: true)
    }
}
