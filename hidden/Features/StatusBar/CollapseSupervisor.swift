//
//  CollapseSupervisor.swift
//  Tuckaway
//

import Foundation

// Keeps the bar in the state the user left it in when a collapse is interrupted
// or fails. The engine only reports what happened; this decides whether to try
// again and when. The delay and everything about the menu bar are passed in, so
// the unit tests drive it with a real engine and no timers.
final class CollapseSupervisor {
    // What the controller provides. All called on the main queue.
    struct Hooks {
        // Whether a collapse now would get in the user's way (the pointer is in
        // the menu bar, or a mouse button is down).
        var isUserBusy: () -> Bool = { false }
        // Whether something else holds the bar open (an external display).
        var isHeldOpen: () -> Bool = { false }
        // The user-facing collapse, which ends in `collapse()` below.
        var requestCollapse: () -> Void = {}
        var startAutoCollapse: () -> Void = {}
        var cancelAutoCollapse: () -> Void = {}
        // Whether that hides an open bar again by itself.
        var isAutoCollapseOn: () -> Bool = { false }
        // Matches the arrow to the engine's state.
        var updateArrow: () -> Void = {}
        var didCollapse: () -> Void = {}
        var didFailToCollapse: () -> Void = {}
    }

    // Each try reads every icon, so a bar that can't be collapsed is left alone
    // after this many failures in a row, until the user collapses it.
    static let maxFailures = 3
    // Long enough for a launch, a wake or a display change to settle.
    static let settleDelay: TimeInterval = 2
    static let busyDelay: TimeInterval = 1

    var hooks = Hooks()
    private let engine: MenuBarEngine
    private let after: (TimeInterval, DispatchWorkItem) -> Void
    private var failures = 0
    // This collapse puts back a bar that was hidden, so nobody is watching it.
    private var isHidingAgain = false
    private var pending: DispatchWorkItem?
    // Whether the bar should be hidden, so one the engine opens by itself (it
    // couldn't read the icons after a call) is hidden again.
    private var isHidden = false
    // True while layoutMayHaveChanged() is releasing a hidden bar so the
    // settle delay owns the retry rather than auto-collapse.
    private var isInvalidatingLayout = false
    // The bar is open only until things settle.
    var isCollapsePending: Bool { pending != nil }

    init(engine: MenuBarEngine,
         after: @escaping (TimeInterval, DispatchWorkItem) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
         }) {
        self.engine = engine
        self.after = after
        NotificationCenter.default.addObserver(self, selector: #selector(engineStateChanged),
                                               name: .menuBarEngineStateDidChange, object: engine)
    }

    deinit {
        pending?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // `didFail` isn't called for one that's cut short.
    func collapse(didFail: @escaping () -> Void = {}) {
        let isHidingAgain = self.isHidingAgain
        engine.collapse { [weak self] result in
            guard let self else { return }
            switch result {
            case .collapsed:
                self.failures = 0
                self.isHidden = true
                self.hooks.didCollapse()
            case .unavailable:
                self.failures += 1
                didFail()
                self.hooks.didFailToCollapse()
                // With Auto-collapse on, its timer tries again.
                if isHidingAgain, self.failures < Self.maxFailures, !self.hooks.isAutoCollapseOn() {
                    self.collapseSoon()
                }
            }
        }
    }

    // The engine also opens the bar by itself: a collapse whose read or
    // activation failed, or a restriction it couldn't renew. Show the arrow that
    // matches, and let auto-collapse try again.
    @objc private func engineStateChanged() {
        hooks.updateArrow()
        if engine.state == .expanded, isHidden {
            isHidden = false
            collapseSoon()
        }
        guard engine.state == .expanded, failures < Self.maxFailures, !isInvalidatingLayout else { return }
        hooks.startAutoCollapse()
    }

    // An app opened, the Mac woke or the displays changed: the engine shows
    // everything while its layout is stale, and the bar hides again once things
    // settle. Returns whether it was hidden, or about to be.
    @discardableResult
    func layoutMayHaveChanged() -> Bool {
        // A collapse still being worked out counts: the engine drops it without
        // an answer, so an app opening just then (several do at login) left the
        // bar open for good.
        // So does a bar an earlier change opened, still waiting to hide again:
        // a display connecting just after a wake is the same as while hidden.
        let isWaiting = pending != nil
        let wasHiding = engine.state.isCollapsedOrCollapsing || isWaiting
        // What this opens is handled below.
        isHidden = false
        isInvalidatingLayout = wasHiding
        engine.invalidateLayout()
        isInvalidatingLayout = false
        isHidden = engine.state == .collapsed
        if wasHiding && engine.state != .collapsed {
            hooks.didFailToCollapse()
            collapseSoon()
        }
        return wasHiding
    }

    // Something that can make a collapse fail is over: leaving a full-screen
    // Space, where no icon can be read. Only a bar that should be hidden and
    // couldn't be is tried again, never one the user left open.
    func retryAfterFailure() {
        guard failures > 0, engine.state == .expanded else { return }
        failures = 0
        collapseSoon()
    }

    // The user wants the bar open after all.
    func forgetFailures() {
        failures = 0
    }

    // Each call restarts the wait.
    func collapseSoon(after delay: TimeInterval = CollapseSupervisor.settleDelay) {
        pending?.cancel()
        hooks.cancelAutoCollapse()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            guard self.engine.state != .collapsed, !self.hooks.isHeldOpen() else { return }
            if self.hooks.isUserBusy() { return self.collapseSoon(after: Self.busyDelay) }
            self.isHidingAgain = true
            self.hooks.requestCollapse()
            self.isHidingAgain = false
        }
        pending = workItem
        after(delay, workItem)
    }

    // Before the bar opens because the user or an option wants it open.
    func willExpand() {
        isHidden = false
        cancelCollapseSoon()
    }

    // The user or an option decided meanwhile.
    func cancelCollapseSoon() {
        pending?.cancel()
        pending = nil
    }
}
