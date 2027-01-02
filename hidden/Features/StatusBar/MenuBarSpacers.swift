//
//  MenuBarSpacers.swift
//  Tuckaway
//

import CoreGraphics

// Blank items to ⌘-drag between icons, to group them (#159).
enum MenuBarSpacers {
    static let maxCount = 5

    enum Width: Int, CaseIterable {
        case narrow = 8, medium = 16, wide = 32
    }

    static func autosaveName(_ index: Int) -> String {
        "tuckaway_spacer_\(index)"
    }

    // What each spacer's length should be. On macOS 27 Tuckaway can't hide its
    // own items (the arrow would go too), so while collapsed a spacer on the
    // hidden side of the arrow shrinks to nothing instead of leaving a gap. The
    // separator engine pushes them off screen with the other hidden icons.
    static func lengths(spacerMinX: [CGFloat], arrowMinX: CGFloat, isLTR: Bool,
                        collapsed: Bool, width: Width) -> [CGFloat] {
        spacerMinX.map { x in
            let isHiddenSide = isLTR ? x < arrowMinX : x > arrowMinX
            return collapsed && isHiddenSide ? 0 : CGFloat(width.rawValue)
        }
    }

    // Compares each spacer's distance from its own display's arrow edge so a
    // spacer reported on another monitor still collapses on the hidden side.
    static func lengths(spacerFrames: [(frame: CGRect, screenFrame: CGRect?)],
                        arrowFrame: CGRect?,
                        arrowScreenFrame: CGRect?,
                        isLTR: Bool,
                        collapsed: Bool,
                        width: Width) -> [CGFloat] {
        let expanded = CGFloat(width.rawValue)
        guard collapsed, let arrowFrame, arrowFrame.origin != .zero, arrowFrame.width > 0 else {
            return Array(repeating: expanded, count: spacerFrames.count)
        }
        return spacerFrames.map { entry in
            let frame = entry.frame
            // Unplaced spacers report `.zero`; already-collapsed spacers keep a
            // non-zero origin with width 0 and must stay collapsed on re-fit.
            guard frame.origin != .zero else { return expanded }
            let isHiddenSide: Bool
            if let screenFrame = entry.screenFrame, let arrowScreenFrame,
               screenFrame.width > 0, arrowScreenFrame.width > 0 {
                let spacerDistance = isLTR ? screenFrame.maxX - frame.midX : frame.midX - screenFrame.minX
                let arrowDistance = isLTR ? arrowScreenFrame.maxX - arrowFrame.midX : arrowFrame.midX - arrowScreenFrame.minX
                isHiddenSide = spacerDistance > arrowDistance
            } else {
                isHiddenSide = isLTR ? frame.midX < arrowFrame.midX : frame.midX > arrowFrame.midX
            }
            return isHiddenSide ? 0 : expanded
        }
    }
}

// "Show how many icons are hidden": a number next to the arrow while collapsed.
enum HiddenIconCount {
    static func title(count: Int, collapsed: Bool, enabled: Bool) -> String {
        enabled && collapsed && count > 0 ? "\(count)" : ""
    }
}
