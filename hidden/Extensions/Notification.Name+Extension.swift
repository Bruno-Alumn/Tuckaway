//
//  Notification.Name+Extension.swift
//  Hidden Bar
//
//  Created by Peter Luo on 2020/6/26.
//  Copyright © 2020 Dwarves Foundation. All rights reserved.
//

import Cocoa

extension Notification.Name {
    
    static let prefsChanged = Notification.Name("prefsChanged")
    // A check for updates started or ended.
    static let updateCheckChanged = Notification.Name("updateCheckChanged")
    static let alwayHideToggle = Notification.Name("alwayHideToggle")
    static let accessibilityPermissionChanged = Notification.Name("accessibilityPermissionChanged")
    static let locationPermissionChanged = Notification.Name("locationPermissionChanged")
    static let transparentExpandIconToggle = Notification.Name("transparentExpandToggle")
    static let legacyHideUnavailable = Notification.Name("legacyHideUnavailable")
    static let profileChanged = Notification.Name("profileChanged")
}
