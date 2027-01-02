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

    // Replaced by tests. Left alone there it says nothing: the developer may be
    // using VoiceOver.
    static var post: (String) -> Void = { text in
        guard !TestRun.isActive else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

extension NSControl {
    // For a picture next to the text that says the same. VoiceOver reads the cell,
    // so hiding only the view does nothing.
    func hideFromVoiceOver() {
        setAccessibilityElement(false)
        cell?.setAccessibilityElement(false)
    }
}
