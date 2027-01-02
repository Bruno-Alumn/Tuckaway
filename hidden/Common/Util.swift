//
//  Util.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/29/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit
import ApplicationServices
import Foundation


class Util {
    
    @discardableResult
    static func setUpAutoStart(isAutoStart: Bool) -> Bool {
        // SMAppService (macOS 13+) registers the main app itself as a login item;
        // no helper app, no distributed-notification kill dance.
        guard AutoStart.mayRegisterThisCopy else {
            NSLog("AutoStart: a development build leaves login items alone")
            return false
        }
        return AutoStart.apply(enabled: isAutoStart)
    }
    
    // Why Start at Login didn't change, instead of a switch that flips back.
    static func showLoginItemFailure() {
        let alert = NSAlert()
        alert.messageText = "Could not update the login item".localized
        alert.informativeText = "Check System Settings > General > Login Items and make sure Tuckaway is allowed.".localized
        alert.alertStyle = .warning
        alert.runModal()
    }

    static func showPrefWindow() {
        let prefWindow = PreferencesWindowController.shared.window
        prefWindow?.bringToFront()
    }

    // macOS 27 hiding reads the menu-bar sections through Accessibility; without
    // the permission the arrow does nothing, so the UI checks this to explain why.
    static var isAccessibilityPermissionMissing: Bool {
        return MenuBarEngineFactory.usesNativeVisibility && !AXIsProcessTrusted()
    }

    // macOS 27 renamed the Accessibility pane in Privacy & Security.
    static var hasRenamedAccessibilityPane: Bool {
        if #available(macOS 27.0, *) { return true }
        return false
    }

    // The prompt adds Tuckaway to the Accessibility list (so the user only has
    // to flip the switch); the pane is opened too because the prompt is shown at
    // most once per launch and is easy to dismiss.
    static func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPrivacySettings("Privacy_Accessibility")
    }

    // Opens the pane too: macOS shows the prompt only the first time an app asks.
    static func requestScreenRecordingPermission(isGranted: Bool = CGPreflightScreenCaptureAccess(),
                                                 request: () -> Void = { LiveInput.requestScreenCaptureAccess() },
                                                 open: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        guard !isGranted else { return }
        request()
        openPrivacySettings("Privacy_ScreenCapture", open: open)
    }

    private static func openPrivacySettings(_ pane: String, open: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        let settings: String
        if #available(macOS 27.0, *) {
            settings = "com.apple.settings.PrivacySecurity.extension"
        } else {
            settings = "com.apple.preference.security"
        }
        if let url = URL(string: "x-apple.systempreferences:\(settings)?\(pane)") { open(url) }
    }

    // macOS posts this when any app's Accessibility grant changes. The trust
    // value lags the notification slightly, hence the delay before re-checking.
    @discardableResult
    static func observeAccessibilityPermissionChanges() -> NSObjectProtocol? {
        guard !TestRun.isActive else { return nil }
        return DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NotificationCenter.default.post(name: .accessibilityPermissionChanged, object: nil)
            }
        }
    }

}
