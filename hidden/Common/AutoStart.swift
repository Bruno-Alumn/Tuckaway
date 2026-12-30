//
//  AutoStart.swift
//  Hidden Bar
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import Foundation
import ServiceManagement

// The login-item surface of SMAppService behind a protocol so the apply logic is
// unit-testable without touching the real system registration.
protocol LoginItemServing {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemServing {}

enum LegacyLoginItemMigration {
    private static let migratedKey = "smAppServiceMigrated"

    @discardableResult
    static func migrate(defaults: UserDefaults = .standard,
                        setEnabled: (CFString, Bool) -> Bool = SMLoginItemSetEnabled) -> Bool {
        guard !defaults.bool(forKey: migratedKey) else { return true }
        let succeeded = setEnabled("com.dwarvesv.LauncherApplication" as CFString, false)
        if succeeded {
            defaults.set(true, forKey: migratedKey)
        } else {
            NSLog("Legacy login-item cleanup failed; it will be retried on the next launch")
        }
        return succeeded
    }
}

enum AutoStart {
    // A copy in Xcode's build folder must never open at login. It shares its
    // settings with the installed copy, so with Start at Login on, one run (or one
    // test run) used to register the build as a second login item, and both
    // copies opened at the next login.
    static func mayRegister(bundleURL: URL, isDebugBuild: Bool) -> Bool {
        return !isDebugBuild && !bundleURL.path.contains("/Build/Products/")
    }

    static var mayRegisterThisCopy: Bool {
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif
        return mayRegister(bundleURL: Bundle.main.bundleURL, isDebugBuild: isDebugBuild)
    }

    // Returns whether the system ended up in the desired state. A throw is one
    // failure mode; a register() that lands on .requiresApproval (or any status
    // other than the terminal one) is another, so the post-call status is what
    // decides, not the absence of an error.
    @discardableResult
    static func apply(enabled: Bool, service: LoginItemServing = SMAppService.mainApp) -> Bool {
        do {
            if enabled {
                if service.status != .enabled { try service.register() }
            } else {
                if service.status != .notRegistered { try service.unregister() }
            }
        } catch {
            NSLog("AutoStart: \(enabled ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
        let ok = service.status == (enabled ? SMAppService.Status.enabled : .notRegistered)
        NSLog("AutoStart: status = \(service.status.rawValue)")
        return ok
    }
}
