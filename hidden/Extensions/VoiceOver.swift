//
//  VoiceOver.swift
//  Tuckaway
//

import AppKit

enum VoiceOver {
    // Says something that only shows on screen otherwise. Does nothing while no
    // assistive app is listening.
    static func announce(_ text: String) {
        post(text)
    }

    // Replaced by tests.
    static var post: (String) -> Void = { text in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}
