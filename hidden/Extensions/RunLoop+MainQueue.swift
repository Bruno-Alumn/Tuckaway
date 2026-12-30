//
//  RunLoop+MainQueue.swift
//  Tuckaway
//

import Foundation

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
