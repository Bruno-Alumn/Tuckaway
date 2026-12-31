//
//  SetupCheck.swift
//  Tuckaway
//

import Foundation

// "Check Your Setup" in Settings: the handful of things that stop Tuckaway from
// hiding anything, checked in one place and explained in the app.
//
// Every check here is a value the caller measured (permissions, settings,
// whether the arrow is where it should be); nothing in this file asks the system
// anything, so the reasons can be tested and translated one at a time.
struct SetupCheck {
    enum Issue: Equatable {
        // The App Store build on macOS 27, which can't hide icons at all.
        case hidingUnavailable
        // No Device Control and Data Access (macOS 27's name for
        // Accessibility): the sections can't be read, so nothing hides.
        case missingAccessibility
        // Screen Recording is off, which the separate hidden-items bar needs.
        case missingScreenRecording
        // macOS 13–26, where hiding needs no permission but clicking an icon in
        // the separate bar does.
        case separateBarCannotClick
        // macOS 13–26: clicking or scrolling the menu bar, or clicking into a
        // window, asks Accessibility what is under the pointer.
        case menuBarClicksNeedAccess
        // Icons are all on the visible side, so collapsing would hide nothing.
        case nothingToHide
        // macOS 27: the icons haven't been read since Tuckaway opened, or since
        // an app opened or the displays changed, so whether anything hides isn't known.
        case layoutUnread
        // macOS 27: the last try at reading them found no place for the arrow or
        // an icon, so nothing hides.
        case layoutReadFailed
        // The arrow was left off screen (macOS 13–26); repairing it puts it back.
        case arrowOffScreen
        // macOS 13–26: the separator was dragged to the visible side of the arrow,
        // so nothing hides; repairing it puts the arrow back.
        case separatorMisplaced
        // A profile has a place, but Location access is denied, so it never
        // switches.
        case missingLocation
        // The same, but macOS hasn't asked yet: the profile came from another Mac.
        case locationNotAsked
        // Launch at login is on, but switched off in macOS's Login Items.
        case loginItemOff
    }

    struct Inputs {
        let hidingUnavailable: Bool
        let runsNativeHiding: Bool
        let isAccessibilityGranted: Bool
        let usesSeparateBar: Bool
        let isScreenRecordingGranted: Bool
        let hiddenIconCount: Int
        // Nil where the sections aren't read at all.
        let layoutIsReadable: Bool?
        let isArrowOnScreen: Bool
        var isSeparatorMisplaced = false
        var didLayoutReadFail = false
        var placesNeedLocation = false
        var isLocationUnasked = false
        var usesMenuBarClicks = false
        var isLoginItemOff = false
    }

    // The issues to show, most likely to matter first. A build that can't hide,
    // or a missing permission, makes the rest meaningless, so each stands alone.
    static func issues(_ inputs: Inputs) -> [Issue] {
        hidingIssues(inputs) + (inputs.isLoginItemOff ? [.loginItemOff] : [])
    }

    private static func hidingIssues(_ inputs: Inputs) -> [Issue] {
        guard !inputs.hidingUnavailable else { return [.hidingUnavailable] }
        // macOS 13–26: hiding needs no permission. The arrow and its
        // separator are what can go wrong; on 27 Tuckaway's own items are always shown. The
        // separate bar and clicks on the menu bar do need permissions.
        guard inputs.runsNativeHiding else {
            var issues: [Issue] = !inputs.isArrowOnScreen ? [.arrowOffScreen]
                : inputs.isSeparatorMisplaced ? [.separatorMisplaced] : []
            if inputs.usesSeparateBar && !inputs.isScreenRecordingGranted { issues.append(.missingScreenRecording) }
            if inputs.usesSeparateBar && !inputs.isAccessibilityGranted { issues.append(.separateBarCannotClick) }
            if inputs.usesMenuBarClicks && !inputs.isAccessibilityGranted { issues.append(.menuBarClicksNeedAccess) }
            return issues
        }
        guard inputs.isAccessibilityGranted else { return [.missingAccessibility] }
        var issues: [Issue] = []
        if inputs.usesSeparateBar && !inputs.isScreenRecordingGranted {
            issues.append(.missingScreenRecording)
        }
        // An earlier reading may still be there, but nothing hides by it.
        if inputs.didLayoutReadFail {
            issues.append(.layoutReadFailed)
        } else if inputs.layoutIsReadable == false {
            issues.append(.layoutUnread)
        } else if inputs.layoutIsReadable == true && inputs.hiddenIconCount == 0 {
            issues.append(.nothingToHide)
        }
        if inputs.placesNeedLocation {
            issues.append(inputs.isLocationUnasked ? .locationNotAsked : .missingLocation)
        }
        return issues
    }
}
