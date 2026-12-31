//
//  RunLoop+MainQueue.swift
//  Tuckaway
//

import AppKit

extension RunLoop {
    // For showing an alert from a main-queue block: while `runModal` runs inside
    // one, the main queue delivers nothing else, so timers and results across
    // the app wait until the alert is closed. A run loop block has no such effect.
    // Callable from any thread; waits for an open menu or alert to go first.
    static func afterMainQueue(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}

extension Timer {
    // Also fires while an alert is open, which can be for hours when an update is
    // offered; an ordinary timer waits. Not under an open menu, though.
    static func scheduledAlsoDuringAlerts(withTimeInterval interval: TimeInterval, repeats: Bool,
                                          block: @escaping (Timer) -> Void) -> Timer {
        let timer = scheduledTimer(withTimeInterval: interval, repeats: repeats, block: block)
        RunLoop.main.add(timer, forMode: .modalPanel)
        return timer
    }
}
