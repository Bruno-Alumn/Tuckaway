//
//  SingleInstance.swift
//  Tuckaway
//

import Foundation

// Keeps a second copy of Tuckaway from running: each copy adds its own arrow and
// hides icons on its own.
//
// Looking for another copy in the list of running apps isn't enough when two
// start together, as login items do: each can miss the other (two stay) or see
// it (none stays). A lock on a file has exactly one holder, and the kernel lets
// go of it when that process ends, however it ends.
final class SingleInstanceLock {
    // Not the temporary directory: macOS clears old files there, and a copy
    // that recreated the file would lock a different one.
    static var defaultURL: URL? {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("instance.lock")
    }

    enum Outcome: Equatable {
        case acquired
        case heldElsewhere
        // The file can't be created or locked; the caller has to do without.
        case unavailable
    }

    private let url: URL
    private var descriptor: Int32 = -1

    init(url: URL) {
        self.url = url
    }

    deinit {
        release()
    }

    func acquire() -> Outcome {
        guard descriptor < 0 else { return .acquired }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Close-on-exec, or the shell that relaunches Tuckaway after an update
        // would inherit the lock and keep the new copy out.
        let opened = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard opened >= 0 else { return .unavailable }
        if flock(opened, LOCK_EX | LOCK_NB) == 0 {
            descriptor = opened
            return .acquired
        }
        let isHeld = errno == EWOULDBLOCK
        close(opened)
        return isHeld ? .heldElsewhere : .unavailable
    }

    func release() {
        guard descriptor >= 0 else { return }
        close(descriptor)
        descriptor = -1
    }
}

// Whether this copy may stay, given the lock and the other copies on the list of
// running apps. Those still matter: versions before the lock don't take it.
enum SingleInstance {
    // A copy that is quitting holds the lock a moment longer, so a launch right
    // after it tries again before giving up.
    static let lockWait: TimeInterval = 1
    // How long the holder waits for other copies to go. Must be clearly longer
    // than lockWait: a copy still trying for the lock is about to quit, and the
    // holder mustn't mistake it for an older version that will stay.
    static let otherCopiesWait: TimeInterval = 3

    static func mayStay(acquire: () -> SingleInstanceLock.Outcome,
                        isAnotherCopyRunning: () -> Bool,
                        pause: (TimeInterval) -> Void) -> Bool {
        let step = 0.1
        var outcome = acquire()
        var waited = 0.0
        while outcome == .heldElsewhere && waited < lockWait {
            pause(step)
            waited += step
            outcome = acquire()
        }
        switch outcome {
        case .heldElsewhere:
            return false
        // Without a lock too: a copy that starts another one is about to quit.
        case .unavailable, .acquired:
            waited = 0
            while isAnotherCopyRunning() {
                guard waited < otherCopiesWait else { return false }
                pause(step)
                waited += step
            }
            return true
        }
    }
}
