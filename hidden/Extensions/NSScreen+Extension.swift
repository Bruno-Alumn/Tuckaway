//
//  NSScreen+Extension.swift
//  Tuckaway
//

import AppKit

extension NSScreen {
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
