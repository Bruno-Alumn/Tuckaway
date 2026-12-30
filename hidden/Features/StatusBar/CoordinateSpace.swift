//
//  CoordinateSpace.swift
//  Tuckaway
//

import CoreGraphics

// The menu bar's two vertical origins. Accessibility and Quartz (window frames)
// measure y down from the top of the primary screen; AppKit measures it up from
// the bottom of the primary screen. Converting between them is a few lines, but
// getting the reference edge wrong moves every rectangle, so it lives here, away
// from the capture code, where it can be tested.
enum MenuBarCoordinateSpace {
    // The menu bar's height on a screen, from the strip above its visible frame.
    // With "Automatically hide and show the menu bar" there is no strip, even
    // while the bar shows; it is then as tall as the notch, or a standard bar.
    static func menuBarHeight(screenMaxY: CGFloat, visibleMaxY: CGFloat, notchHeight: CGFloat,
                              standardHeight: CGFloat) -> CGFloat {
        let strip = screenMaxY - visibleMaxY
        return max(strip >= 1 ? strip : notchHeight, standardHeight)
    }

    // The screens that have a menu bar. With "Displays have separate Spaces" off
    // that's only the first, and the top of any other belongs to its windows.
    static func screensWithMenuBar<Screen>(_ screens: [Screen], haveSeparateSpaces: Bool) -> [Screen] {
        haveSeparateSpaces ? screens : Array(screens.prefix(1))
    }

    // A panel hanging from the menu bar, centered on the arrow but on the screen.
    static func panelFrame(size: CGSize, below arrow: CGRect, screen: CGRect, menuBarBottom: CGFloat) -> CGRect {
        let x = min(max(arrow.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        return CGRect(x: x, y: menuBarBottom - 6 - size.height, width: size.width, height: size.height)
    }

    struct Conversion {
        // The primary screen's top edge in AppKit's coordinates. Quartz calls it
        // zero, so this is the one number both spaces share.
        let referenceMaxY: CGFloat

        // Before any screen has reported a frame, there is no shared top edge; the
        // caller's own value keeps the rectangle near where it already is instead
        // of flipping every coordinate.
        init(primaryScreenMaxY: CGFloat?, fallbackMaxY: CGFloat) {
            referenceMaxY = primaryScreenMaxY ?? fallbackMaxY
        }
    }

    static func appKitRect(fromQuartz rect: CGRect, in space: Conversion) -> CGRect {
        flipped(rect, in: space, edge: rect.maxY)
    }

    static func quartzRect(fromAppKit rect: CGRect, in space: Conversion) -> CGRect {
        flipped(rect, in: space, edge: rect.maxY)
    }

    // Whether a status item (Quartz rectangle) sits in the hidden section: on the
    // far side of the separator from the arrow, allowing a point of overlap.
    static func isInHiddenSection(_ item: CGRect, separator: CGRect, expandCollapse: CGRect) -> Bool {
        if expandCollapse.minX >= separator.minX {
            return item.maxX <= separator.minX + 1
        }
        return item.minX >= separator.maxX - 1
    }

    static func quartzPoint(fromAppKit point: CGPoint, in space: Conversion) -> CGPoint {
        CGPoint(x: point.x, y: space.referenceMaxY - point.y)
    }

    // Both spaces put x in the same place and differ only in which end of the
    // screen y counts from, so the conversion is the same in both directions: the
    // distance of the rectangle's opposite edge from the shared top.
    private static func flipped(_ rect: CGRect, in space: Conversion, edge: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: space.referenceMaxY - edge, width: rect.width, height: rect.height)
    }
}

// Which of an app's windows is what a click on its icon opened, and not an
// ordinary window. Both are in Quartz coordinates.
enum MenuBarIconWindow {
    // How far below the icon a window's top may be and still hang from it.
    static let maximumGap: CGFloat = 40
    // An ordinary window can sit under the icon by chance, a zoomed one always does.
    static let maximumWidth: CGFloat = 800

    // Menus, popovers and status-level panels aren't on the ordinary level. A few
    // apps open their panel on it, but place it at the icon. Anything macOS
    // doesn't say counts as opened from the icon, so it's never cut short.
    static func isOpened(from icon: CGRect, layer: Int?, frame: CGRect?) -> Bool {
        guard let layer, layer == 0, let frame else { return true }
        return frame.minY >= icon.minY && frame.minY <= icon.maxY + maximumGap
            && frame.minX <= icon.maxX && frame.maxX >= icon.minX && frame.width < maximumWidth
    }
}
