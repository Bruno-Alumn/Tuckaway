//
//  LiveInput.swift
//  Tuckaway
//

import AppKit
import ApplicationServices

// Input of the user's that Tuckaway watches, and presses it makes for them. In
// tests it does neither: they run while the developer is using the Mac.
enum LiveInput {
    static func addGlobalMonitor(for events: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) -> Any? {
        TestRun.isActive ? nil : NSEvent.addGlobalMonitorForEvents(matching: events, handler: handler)
    }

    static func addLocalMonitor(for events: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        TestRun.isActive ? nil : NSEvent.addLocalMonitorForEvents(matching: events, handler: handler)
    }

    static func post(_ event: CGEvent) {
        guard !TestRun.isActive else { return }
        event.post(tap: .cghidEventTap)
    }

    static func press(_ element: AXUIElement) {
        guard !TestRun.isActive else { return }
        AXUIElementPerformAction(element, kAXPressAction as CFString)
    }

    static func requestScreenCaptureAccess() {
        guard !TestRun.isActive else { return }
        CGRequestScreenCaptureAccess()
    }

    // Switching out of .prohibited in a test run would make the installed copy
    // open the menu bar and let tests steal focus from the developer.
    static func setAccessoryActivationPolicy(activate: Bool? = nil) {
        guard !TestRun.isActive else { return }
        NSApp.setActivationPolicy(.accessory)
        if let activate {
            if activate {
                NSApp.activate(ignoringOtherApps: true)
            } else {
                NSApp.deactivate()
            }
        }
    }
}

protocol ClickObserving: AnyObject {
    func stop()
}

// Watches left clicks anywhere, including in Tuckaway's own windows. On macOS 27
// an NSEvent global monitor can miss clicks entirely (seen in a macOS 27 VM,
// where it reported none while an event tap saw every one), so a listen-only
// event tap is used when Accessibility allows it, and NSEvent monitors
// otherwise. The handler runs on the main thread.
final class ClickObserver: ClickObserving {
    private let handler: () -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var monitors: [Any] = []

    init(_ type: NSEvent.EventType, handler: @escaping () -> Void) {
        self.handler = handler
        guard !TestRun.isActive else { return }
        let cgType: CGEventType = type == .leftMouseDown ? .leftMouseDown : .leftMouseUp
        let callback: CGEventTapCallBack = { _, eventType, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let observer = Unmanaged<ClickObserver>.fromOpaque(info).takeUnretainedValue()
            if eventType == .tapDisabledByTimeout || eventType == .tapDisabledByUserInput {
                if let tap = observer.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else {
                observer.handler()
            }
            return Unmanaged.passUnretained(event)
        }
        if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                       eventsOfInterest: CGEventMask(1) << cgType.rawValue,
                                       callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) {
            self.tap = tap
            source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            let mask = NSEvent.EventTypeMask(rawValue: 1 << type.rawValue)
            if let global = LiveInput.addGlobalMonitor(for: mask, handler: { _ in handler() }) {
                monitors.append(global)
            }
            if let local = LiveInput.addLocalMonitor(for: mask, handler: { event in handler(); return event }) {
                monitors.append(local)
            }
        }
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    deinit {
        stop()
    }
}
