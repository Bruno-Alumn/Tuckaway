//
//  NSWindow+Extension.swift
//  Hidden Bar
//
//  Created by phucld on 3/6/20.
//  Copyright © 2020 Dwarves Foundation. All rights reserved.
//

import AppKit

extension NSWindow {
    func bringToFront() {
        if !TestRun.isActive {
            NSApp.activate(ignoringOtherApps: true)
        }
        if isMiniaturized {
            deminiaturize(nil)
        }
        makeKeyAndOrderFront(nil)
    }
}

