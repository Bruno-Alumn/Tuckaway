//
//  StatusBarController.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/30/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit
import ApplicationServices
import CoreLocation

// macOS persists status-item positions before the items are created. Larger
// values sit further left; the required outer-to-inner order is always-hidden,
// separator, arrow. Repair only misplaced items and keep the separator anchored.
enum StatusItemPositions {
    private static let arrowKey = "NSStatusItem Preferred Position hiddenbar_expandcollapse"
    private static let separatorKey = "NSStatusItem Preferred Position hiddenbar_separate"
    private static let alwaysHiddenKey = "NSStatusItem Preferred Position hiddenbar_terminate"
    private static let slotGap: Double = 50
    static var isLayoutLTR: Bool { NSApplication.shared.userInterfaceLayoutDirection == .leftToRight }

    static func repairIfNeeded(isLTR: Bool = isLayoutLTR) {
        let defaults = Preferences.store
        let arrow = defaults.object(forKey: arrowKey) as? Double
        let separator = defaults.object(forKey: separatorKey) as? Double
        let alwaysHidden = defaults.object(forKey: alwaysHiddenKey) as? Double
        if arrow == nil && separator == nil && alwaysHidden == nil { return }
        if isOrderValid(arrow: arrow, separator: separator, alwaysHidden: alwaysHidden, isLTR: isLTR) { return }

        guard let separator = separator else {
            defaults.removeObject(forKey: alwaysHiddenKey)
            return
        }
        let repairedArrow = isOuter(separator, than: arrow, isLTR: isLTR) ? arrow : inward(of: separator, isLTR: isLTR)
        let repairedAlwaysHidden = alwaysHidden.map { isOuter($0, than: separator, isLTR: isLTR) ? $0 : outward(of: separator, isLTR: isLTR) }
        if let repairedArrow = repairedArrow {
            defaults.set(repairedArrow, forKey: arrowKey)
        }
        if let repairedAlwaysHidden = repairedAlwaysHidden {
            defaults.set(repairedAlwaysHidden, forKey: alwaysHiddenKey)
        }
    }

    static func pullArrowInside(isLTR: Bool = isLayoutLTR) {
        let defaults = Preferences.store
        guard let separator = defaults.object(forKey: separatorKey) as? Double else {
            reset()
            return
        }
        defaults.set(inward(of: separator, isLTR: isLTR), forKey: arrowKey)
    }

    private static func reset() {
        let defaults = Preferences.store
        defaults.removeObject(forKey: arrowKey)
        defaults.removeObject(forKey: separatorKey)
        defaults.removeObject(forKey: alwaysHiddenKey)
    }

    private static func inward(of position: Double, isLTR: Bool) -> Double {
        max(0, isLTR ? position - slotGap : position + slotGap)
    }

    private static func outward(of position: Double, isLTR: Bool) -> Double {
        max(0, isLTR ? position + slotGap : position - slotGap)
    }

    private static func isOrderValid(arrow: Double?, separator: Double?, alwaysHidden: Double?, isLTR: Bool) -> Bool {
        isOuter(alwaysHidden, than: separator, isLTR: isLTR) && isOuter(separator, than: arrow, isLTR: isLTR)
    }

    private static func isOuter(_ outer: Double?, than inner: Double?, isLTR: Bool) -> Bool {
        guard let outer = outer else { return true }
        guard let inner = inner else { return false }
        return isLTR ? outer > inner : outer < inner
    }
}

class StatusBarController: MenuBarItemProvider {
    
    //MARK: - Variables
    private var timer:Timer? = nil
    private let environment: StatusBarEnvironment
    private var accessibilityPermission: AccessibilityPermissionTransition

    //MARK: - BarItems

    private var btnExpandCollapse: NSStatusItem
    private var btnSeparate: NSStatusItem
    private var btnAlwaysHidden:NSStatusItem? = nil

    //MARK: - Notch Overflow
    private var notchOverflowController = NotchOverflowController()
    private lazy var hiddenItemsBarController = environment.makeSeparateBar()
    private lazy var hiddenItemsCaptureShieldController = environment.makeCaptureShield()
    private let hiddenItemsSeparatorOverlayController = HiddenItemsBarSeparatorOverlayController()
    private lazy var hiddenItemsFreezeController = environment.makeFreeze()
    // Bumped by every expand and collapse, so a capture, or on macOS 27 a click,
    // that is still in flight doesn't act on a bar the user has since changed.
    private var hiddenItemsRequest = 0
    // Before macOS 27: the menu bar opens and hides again while the separate bar
    // is made, so its state says nothing about what the user wants.
    private var isOpeningSeparateBar = false
    private(set) var nativeMenuWatchTimer: Timer?
    // Fires at the start of every minute while any profile has a schedule.
    private var profileScheduleTimer: Timer?
    private let profileLocation = ProfileLocationMonitor()
    // What the place in use was decided by.
    private var lastLocation: CLLocation?
    private var activityRevealTimer: Timer?
    private var spacerItems: [NSStatusItem] = []
    private let activityReveal = ActivityRevealMonitor()
    private var hoverRowLeaveTimer: Timer?
    private let newAppPrompt = NewMenuBarAppPromptController()
    private lazy var arrowNotice = environment.makeArrowNotice()
    // Set by Not Now, so a bar that keeps losing the arrow doesn't re-offer the
    // panel on every collapse until Tuckaway is relaunched.
    private var arrowNoticeDeclined = false
    private lazy var hiddenIconSearch = environment.makeIconSearch()
    private let profilesStore = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
    private var newAppQueue = NewAppQuestionQueue()
    // The last answer to the new-app question, so it can be undone for a few
    // minutes (NewAppAnswerUndo).
    var newAppAnswer: NewAppAnswerUndo?
    private var activeExpandCollapseFrame: CGRect?
    private var activeStatusItemScreen: NSScreen?
    private var didExpandForExternalDisplay = false { didSet { isHideOwedDespiteDisplay = false } }
    // A lock/sleep collapse while docked is temporary; restore the display hold on wake/unlock.
    private var wasExpandedForExternalDisplayBeforeLock = false
    private var isScreenLocked = false
    // It was open already, so it doesn't hide because the display goes.
    private var wasOpenBeforeExternalDisplay = false
    // The user hid it all the same, and that was cut short or failed: trying again
    // is fine. The display holds it until it's hidden.
    private var isHideOwedDespiteDisplay = false
    private var externalDisplays: Set<CGDirectDisplayID>
    private var screenLayout: [StatusBarEnvironment.ScreenLayout] = []
    private var alwaysHiddenWorkItem: DispatchWorkItem?
    // The hide at launch is over: the bar hid, a display holds it, or the user kept
    // it open. Until then one that succeeds opens the bar again for a display,
    // unless the user or the lock screen asked for it.
    private var isLaunchHideOver = false
    private var isHideAsked = false
    private var appliedExpandWhenExternalDisplay = Preferences.expandWhenExternalDisplayConnected
    private var configurationDragMonitor: Any?
    private var commandKeyMonitors: [Any] = []
    private var commandPointerMonitor: Any?
    private var runningAppsObservation: NSKeyValueObservation?
    // The bar was expanded by holding ⌘ over it, not by the user's choice.
    private var isExpandedForCommand = false
    // The bar was already expanded, with a restriction (Always Hidden) temporarily lifted for ⌘-drag.
    private var isSuspendedForCommand = false
    private var accessibilityPermissionObserver: NSObjectProtocol?
    // Which closed the separate bar, or an icon opened from it.
    private var didCommandCloseRow = false
    // Still held from a shortcut, so it's no wish to drag.
    private var isCommandFromShortcut = false
    private var isTemporarilyExpandedForConfigurationDrag = false
    // The collapse under way was asked for with the shortcut.
    private var announcesCollapse = false
    private var configurationDragCollapseWorkItem: DispatchWorkItem?
    
    var toggleItem: NSStatusItem { btnExpandCollapse }
    var separatorItem: NSStatusItem { btnSeparate }
    var alwaysHiddenItem: NSStatusItem? { btnAlwaysHidden }
    
    // How hiding is achieved (separator lengths) lives in the engine; this class
    // owns the items, the UI, and when to collapse or expand.
    private var didCreateMenuBarEngine = false
    private var arrowOpensBar = false
    private lazy var menuBarEngine: MenuBarEngine = {
        didCreateMenuBarEngine = true
        return environment.makeEngine(self)
    }()
    // When to hide again after an interrupted or failed collapse.
    private lazy var collapseSupervisor = CollapseSupervisor(engine: menuBarEngine, after: environment.after)
    
    private let imgIconLine = NSImage(named:NSImage.Name("ic_line"))
    
    private var isCollapsed: Bool {
        return menuBarEngine.state == .collapsed
    }

    // Reading the icons before hiding them can take a second or more. What opens a
    // hidden bar stops that too, or the icons go away all the same.
    private var isCollapsedOrCollapsing: Bool {
        return menuBarEngine.state.isCollapsedOrCollapsing
    }

    private var usesSeparateHiddenItemsBar: Bool {
        return Preferences.showHiddenItemsInSeparateBar
    }

    private var isSeparateHiddenItemsBarVisible: Bool {
        hiddenItemsBarController.isVisible
    }

    // Open, being made, or an icon of it is.
    private var isSeparateBarInUse: Bool {
        isSeparateHiddenItemsBarVisible || isOpeningSeparateBar || hiddenSectionPeeker?.isPeeking == true
    }

    // An icon picked in the separate bar or Find Hidden Icon was just clicked, or
    // its menu is still open. Hiding would take the icon from under it.
    private var isPickedIconInUse: Bool {
        nativeMenuWatchTimer?.isValid == true
    }

    // Not while an icon of the separate bar is: its app may be the one coming forward.
    private var hasOpenBar: Bool {
        !isCollapsed || isSeparateHiddenItemsBarVisible || isOpeningSeparateBar
    }

    private var isMenuBarGeometryReady: Bool {
        guard let arrowOrigin = btnExpandCollapse.button?.window?.frame.origin else { return false }
        guard arrowOrigin != .zero else { return false }
        if MenuBarEngineFactory.usesNativeVisibility { return true }
        guard let separatorOrigin = btnSeparate.button?.window?.frame.origin else { return false }
        return separatorOrigin != .zero
    }
    
    private var isBtnAlwaysHiddenValidPosition: Bool {
        if !Preferences.alwaysHiddenSectionEnabled { return true }
        return menuBarEngine.isAlwaysHiddenSeparatorPlaced
    }
    
    private var isToggle = false
    static let rapidClickDelay: TimeInterval = 0.3
    private var isManagingItems = false
    // The bar was hidden before, or something wanted it hidden meanwhile.
    private var hidesAfterManaging = false
    // When the last click on the arrow was, on the clock of NSEvent.timestamp.
    private var lastPress: TimeInterval?
    private var didAskForAccessibility = false
    private var arrowRescueCount = 0
    // Repairs didn't bring the arrow back; it's reachable only in an open bar.
    private var isArrowLost = false {
        didSet { if !isArrowLost { arrowNotice.hide() } }
    }

    private var hoverMonitor: Any?
    private var hoverDwellTimer: Timer?
    private var emptyMenuBarObserver: ClickObserving?
    private var emptyMenuBarObserverLacksTap = false
    private var scrollMonitor: Any?
    private var scrollLocalMonitor: Any?
    private var scrollGesture = MenuBarScrollGesture()
    private var windowClickObserver: ClickObserving?
    private var windowClickObserverLacksTap = false

    private var isMouseInMenuBar: Bool { environment.isMouseInMenuBar() }
    private var isMouseButtonDown: Bool { environment.isMouseButtonDown() }
    // With a little room around it, so the edge isn't a trap.
    private var isMouseInSeparateBar: Bool {
        isSeparateHiddenItemsBarVisible
            && hiddenItemsBarController.frame.insetBy(dx: -8, dy: -8).contains(environment.mouseLocation())
    }

    // The preferences window is an ordinary app window, not in the menu bar, so
    // the mouse-in-menubar guard does not cover it. With "use full menu bar on
    // expanding" on, an auto-collapse deactivates the app and dismisses this
    // window mid-edit (#170, same family as #66/#151). Defer the collapse while
    // it is on screen, without creating the controller or loading its window
    // when preferences were never opened.
    private var isPreferencesWindowVisible: Bool {
        return PreferencesWindowController.isVisible
    }
    
    //MARK: - Methods
    init(environment: StatusBarEnvironment = StatusBarEnvironment()) {
        self.environment = environment
        accessibilityPermission = AccessibilityPermissionTransition(isTrusted: !environment.isAccessibilityMissing())
        screenLayout = environment.screenLayout()
        externalDisplays = environment.externalDisplays()
        StatusItemPositions.repairIfNeeded()
        btnExpandCollapse = environment.statusBar.statusItem(withLength: NSStatusItem.variableLength)
        btnSeparate = environment.statusBar.statusItem(withLength: 1)
        setupUI()
        restoreRemovedStatusItems()
        setupCollapseSupervisor()
        setupAlwayHideStatusBar()
        setupNewAppPrompts()
        (menuBarEngine as? ProfileApplying)?.setProfile(profilesStore.profiles.activeApps)
        applyDisplayProfile()
        updateProfileSchedule()
        applyAppTriggeredProfile()
        updateProfilePlaces()
        updateActiveAppIcon()
        updateActivityReveal()
        updateSpacers()
        updateConfigurationDragMonitor()
        updateHoverMonitor()
        updateEmptyMenuBarMonitor()
        updateScrollMonitor()
        updateWindowClickMonitor()
        NotificationCenter.default.addObserver(self, selector: #selector(handleScreenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleSpaceChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleApplicationActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateAutoHide), name: .prefsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateActivityReveal), name: .menuBarEngineStateDidChange, object: menuBarEngine)
        NotificationCenter.default.addObserver(self, selector: #selector(fitSpacersToState), name: .menuBarEngineStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateHiddenCount), name: .menuBarEngineStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateHiddenCount), name: .menuBarEngineHiddenItemsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateExpandAccessibilityLabel), name: .menuBarEnginePresentingDidChange, object: menuBarEngine)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleLockOrSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleUnlockOrScreenWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleScreenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        recordVersions(of: NSWorkspace.shared.runningApplications)
        observeRunningApplications()
        NotificationCenter.default.addObserver(self, selector: #selector(updateExpandIcon), name: .transparentExpandIconToggle, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleLegacyHideUnavailable), name: .legacyHideUnavailable, object: nil)
        accessibilityPermissionObserver = Util.observeAccessibilityPermissionChanges()
        NotificationCenter.default.addObserver(self, selector: #selector(handleAccessibilityPermissionChanged), name: .accessibilityPermissionChanged, object: nil)
        collapseWhenGeometryReady()
        autoCollapseIfNeeded()
    }

    // Wait until macOS has placed both items; zero origins are not a valid order.
    private func collapseWhenGeometryReady(attempt: Int = 0) {
        environment.after(attempt == 0 ? 1.0 : 0.25, DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.isMenuBarGeometryReady || attempt >= 20 {
                // Menu Bar Items keeps the bar open; it collapses when it closes.
                guard !self.isManagingItems else {
                    // Unless the user hid and showed it meanwhile.
                    if !self.isLaunchHideOver { self.hidesAfterManaging = true }
                    return
                }
                if Preferences.areSeparatorsHidden { self.hideSeparators(stopsHide: false) }
                // ⌘ holds the bar open, or it's waiting to hide: that hide is to come.
                guard !self.isLaunchHideOver, !self.isExpandedForCommand, !self.isSuspendedForCommand, !self.collapseSupervisor.isCollapsePending else { return }
                self.collapseMenuBar()
            } else {
                self.collapseWhenGeometryReady(attempt: attempt + 1)
            }
        })
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        if let accessibilityPermissionObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityPermissionObserver)
        }
        for timer in [timer, nativeMenuWatchTimer, profileScheduleTimer, activityRevealTimer, hoverRowLeaveTimer] {
            timer?.invalidate()
        }
        alwaysHiddenWorkItem?.cancel()
        commandKeyMonitors.forEach(environment.removeMonitor)
        if let commandPointerMonitor {
            environment.removeMonitor(commandPointerMonitor)
        }
        if let configurationDragMonitor = configurationDragMonitor {
            environment.removeMonitor(configurationDragMonitor)
        }
        configurationDragCollapseWorkItem?.cancel()
        configurationDragCollapseWorkItem = nil
        isTemporarilyExpandedForConfigurationDrag = false
        hoverDwellTimer?.invalidate()
        if let monitor = hoverMonitor {
            environment.removeMonitor(monitor)
        }
        emptyMenuBarObserver?.stop()
        if let scrollMonitor {
            environment.removeMonitor(scrollMonitor)
        }
        if let scrollLocalMonitor {
            environment.removeMonitor(scrollLocalMonitor)
        }
        windowClickObserver?.stop()
    }

    private func updateHoverMonitor() {
        guard Preferences.hoverToExpand else {
            hoverDwellTimer?.invalidate()
            hoverDwellTimer = nil
            if let hoverMonitor { environment.removeMonitor(hoverMonitor) }
            hoverMonitor = nil
            return
        }
        guard hoverMonitor == nil else { return }
        NSLog("HoverToExpand: enabled, installing global mouse monitor")
        hoverMonitor = environment.addGlobalMonitor(.mouseMoved) { [weak self] _ in
            guard let self = self else { return }
            guard self.isCollapsed && self.isMouseInMenuBar else {
                self.hoverDwellTimer?.invalidate()
                self.hoverDwellTimer = nil
                return
            }
            // Short dwell so a pointer merely passing through doesn't expand.
            guard self.hoverDwellTimer == nil else { return }
            self.hoverDwellTimer = Timer.scheduledAlsoDuringAlerts(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                self.hoverDwellTimer = nil
                // A press means the user is clicking or ⌘-dragging an icon;
                // expanding under it would reflow the bar mid-gesture.
                if self.isCollapsed && self.isMouseInMenuBar && !self.isMouseButtonDown && !self.isPresenting {
                    if self.usesSeparateHiddenItemsBar {
                        self.openHiddenItemsBarOnHover()
                    } else {
                        self.expandMenubar()
                    }
                }
            }
        }
    }

    // Accessibility can arrive after launch, and only then can the event tap
    // be made, so a fallback observer is replaced once it's granted.
    private func updateEmptyMenuBarMonitor() {
        if Preferences.clickEmptyMenuBarToToggle {
            let isTrusted = environment.canClickIcons()
            guard emptyMenuBarObserver == nil || (emptyMenuBarObserverLacksTap && isTrusted) else { return }
            emptyMenuBarObserver?.stop()
            emptyMenuBarObserverLacksTap = !isTrusted
            emptyMenuBarObserver = environment.observeClicks(.leftMouseUp) { [weak self] in
                self?.handleMenuBarClick()
            }
        } else {
            emptyMenuBarObserver?.stop()
            emptyMenuBarObserver = nil
        }
    }

    private func updateScrollMonitor() {
        if Preferences.scrollMenuBarToToggle {
            guard scrollMonitor == nil else { return }
            scrollMonitor = environment.addGlobalMonitor(.scrollWheel) { [weak self] event in
                self?.handleMenuBarScroll(event)
            }
            scrollLocalMonitor = environment.addLocalMonitor(.scrollWheel) { [weak self] event in
                self?.handleMenuBarScroll(event)
                return event
            }
        } else if let scrollMonitor {
            environment.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
            if let scrollLocalMonitor {
                environment.removeMonitor(scrollLocalMonitor)
                self.scrollLocalMonitor = nil
            }
        }
    }

    // Clicks in Tuckaway's own windows (Settings) never count: the decision
    // below skips windows Tuckaway owns.
    private func updateWindowClickMonitor() {
        if Preferences.collapseOnWindowClick {
            let isTrusted = environment.canClickIcons()
            guard windowClickObserver == nil || (windowClickObserverLacksTap && isTrusted) else { return }
            windowClickObserver?.stop()
            windowClickObserverLacksTap = !isTrusted
            windowClickObserver = environment.observeClicks(.leftMouseDown) { [weak self] in
                self?.handleWindowClick()
            }
        } else {
            windowClickObserver?.stop()
            windowClickObserver = nil
        }
    }

    func handleWindowClick() {
        guard mayCollapseAfterWindowClick else { return }
        // Give the clicked window a moment to come forward first.
        environment.after(0.25, DispatchWorkItem { [weak self] in
            guard let self, self.mayCollapseAfterWindowClick else { return }
            let frontmost = self.environment.frontmostApp()
            let ownPid = ProcessInfo.processInfo.processIdentifier
            guard ExpandCollapseActionResolver.mayCollapseAfterWindowClick(
                    frontmostApp: frontmost?.pid, frontmostIsRegular: frontmost?.isRegular == true, ownPid: ownPid) else { return }
            self.hitTest { [weak self] hit in
                guard let self, self.mayCollapseAfterWindowClick,
                      ExpandCollapseActionResolver.shouldCollapseAfterWindowClick(
                        clickedApp: hit.app, frontmostApp: frontmost?.pid,
                        frontmostIsRegular: frontmost?.isRegular == true, ownPid: ownPid) else { return }
                self.collapseMenuBar()
            }
        })
    }

    private var mayCollapseAfterWindowClick: Bool {
        hasOpenBar && !isMouseInMenuBar && !isMouseInSeparateBar
            && !isManagingItems && !isPresenting
            && !didExpandForExternalDisplay && !isArrowLost && !collapseSupervisor.isCollapsePending
    }

    // What is under the pointer now. No answer, or one that comes too late,
    // means nothing happens.
    private func hitTest(_ completion: @escaping (AccessibilityHit) -> Void) {
        guard let primaryScreenTop = NSScreen.screens.first?.frame.maxY,
              !environment.isAccessibilityMissing() else { return }
        let point = ExpandCollapseActionResolver.accessibilityPoint(forAppKitPoint: environment.mouseLocation(),
                                                                    primaryScreenTop: primaryScreenTop)
        environment.hitTest(point) { if let hit = $0 { completion(hit) } }
    }

    // Only on empty space: some apps use scrolling over their own icon (a
    // volume or brightness slider), and that has to keep working.
    private func handleMenuBarScroll(_ event: NSEvent) {
        guard isMouseInMenuBar, !isMouseButtonDown, !isPresenting, !isManagingItems else { return }
        let direction = scrollGesture.handle(deltaY: event.scrollingDeltaY, deltaX: event.scrollingDeltaX,
                                             began: event.phase.contains(.began), at: event.timestamp)
        if let direction { menuBarWasScrolled(direction) }
    }

    func menuBarWasScrolled(_ direction: MenuBarScrollGesture.Direction) {
        hitTest { [weak self] hit in
            guard let self, ExpandCollapseActionResolver.isEmptyMenuBar(role: hit.role),
                  !self.isPresenting, !self.isManagingItems, self.isShowingHiddenIcons == (direction == .hide) else { return }
            self.expandCollapseIfNeeded()
        }
    }

    private var isShowingHiddenIcons: Bool {
        !isCollapsed || isSeparateBarInUse
    }

    func handleMenuBarClick() {
        // Presentation mode ends with the arrow, not with a stray click while the
        // screen is shared, and Menu Bar Items needs its icons.
        guard isMouseInMenuBar, !isPresenting, !isManagingItems else { return }
        let wasShowing = isShowingHiddenIcons
        hitTest { [weak self] hit in
            // Shown or hidden some other way meanwhile, a toggle would undo that.
            guard let self, ExpandCollapseActionResolver.isEmptyMenuBar(role: hit.role),
                  !self.isPresenting, !self.isManagingItems,
                  self.isShowingHiddenIcons == wasShowing else { return }
            self.expandCollapseIfNeeded()
        }
    }
    
    @objc private func handleScreenParametersChanged() {
        activeExpandCollapseFrame = nil
        activeStatusItemScreen = nil
        // Also posted for changes of brightness range or the Dock, say, which would
        // open a hidden bar until its icons are read again.
        let before = externalDisplays, layoutBefore = screenLayout
        externalDisplays = environment.externalDisplays()
        screenLayout = environment.screenLayout()
        guard externalDisplays != before || screenLayout != layoutBefore else { return }
        let wasCollapsed = invalidateNativeLayoutAfterEnvironmentChange()
        // Only a display coming or going, not a new resolution, may open a bar
        // the user closed.
        if !externalDisplays.isSubset(of: before) || (externalDisplays.isEmpty && !before.isEmpty) {
            wasExpandedForExternalDisplayBeforeLock = false
            // On the lock screen this only notes to open the bar once unlocked.
            applyExternalDisplayPreference(force: wasCollapsed, displaysChanged: true)
        }
        applyDisplayProfile()
        fitSpacersToState()
        hiddenIconSearch.hide()
        // The arrow may fit now. If not, the next hide says so again.
        isArrowLost = false
        // From the start, or the arrow is judged by where it was on a display
        // that's gone.
        autoCollapseIfNeeded()
        guard newAppPrompt.isVisible else { return }
        // The arrow's own window follows a little later.
        environment.after(0.5, DispatchWorkItem { [weak self] in self?.moveNewAppPromptToArrow() })
    }

    // The new-app question stays until answered, so it'd be left on a display
    // that's gone, or away from the menu bar.
    private func moveNewAppPromptToArrow() {
        guard let screen = btnExpandCollapse.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let arrowFrame = btnExpandCollapse.button?.window?.frame ?? .zero
        if newAppPrompt.isVisible { newAppPrompt.move(below: arrowFrame, on: screen) }
    }

    // A new status item or a wake can change the Accessibility inventory just
    // as much as a monitor hot-plug. The native engine releases its global
    // restriction here instead of applying a stale per-display classification.
    @objc private func handleWorkspaceMenuBarChange() {
        invalidateNativeLayoutAfterEnvironmentChange()
        applyScheduledProfile()
    }

    @objc private func handleWake() {
        handleWorkspaceMenuBarChange()
        restoreExternalDisplayHoldAfterUnlock()
        // The timer stood still, so it no longer fires on the minute.
        updateProfileSchedule()
    }

    @objc private func handleUnlockOrScreenWake() {
        restoreExternalDisplayHoldAfterUnlock()
    }

    @objc func handleScreenLocked() {
        isScreenLocked = true
        handleLockOrSleep()
    }

    @objc func handleScreenUnlocked() {
        isScreenLocked = false
        restoreExternalDisplayHoldAfterUnlock()
    }

    private func restoreExternalDisplayHoldAfterUnlock() {
        guard !isScreenLocked, wasExpandedForExternalDisplayBeforeLock else { return }
        wasExpandedForExternalDisplayBeforeLock = false
        guard Preferences.expandWhenExternalDisplayConnected, !environment.externalDisplays().isEmpty else { return }
        applyExternalDisplayPreference(force: true)
    }

    // While a full-screen app covers the menu bar no icon can be read, so a
    // collapse then (at login, say) fails and is given up on.
    @objc private func handleSpaceChange() {
        // The separator engine only fails once it has given up for good.
        guard menuBarEngine is PresentationModeProviding, !environment.isAccessibilityMissing() else { return }
        collapseSupervisor.retryAfterFailure()
    }

    @objc private func handleApplicationActivated(_ notification: Notification) {
        let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        // Tuckaway coming forward (Settings) keeps the previous app's icon.
        if activated?.bundleIdentifier != Bundle.main.bundleIdentifier {
            updateActiveAppIcon(activated)
        }
        // Many menu-bar apps activate themselves when their icon is clicked; the
        // pointer is still in the menu bar then, and collapsing would hide the
        // icon whose menu or popover just opened.
        guard Preferences.autoCollapseOnFocusChange, hasOpenBar,
              !isMouseButtonDown, !isMouseInMenuBar, !isMouseInSeparateBar, !isManagingItems,
              !didExpandForExternalDisplay, !isArrowLost,
              let app = activated,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        // An app that just opened has no icon to read yet.
        guard !collapseSupervisor.isCollapsePending else { return }
        if !isCollapsed, !isOpeningSeparateBar, let age = environment.appAge(app), age < CollapseSupervisor.settleDelay {
            return collapseSupervisor.collapseSoon()
        }
        collapseMenuBar()
    }

    // So nobody walking up to a locked Mac sees the hidden icons.
    @objc private func handleLockOrSleep() {
        guard Preferences.collapseWhenLocked,
              ExpandCollapseActionResolver.shouldCollapseOnLock(
                isCollapsed: isCollapsed, isSeparateBarVisible: isSeparateHiddenItemsBarVisible || isOpeningSeparateBar,
                isPeeking: hiddenSectionPeeker?.isPeeking == true, isManagingItems: isManagingItems) else { return }
        let wasHeldByExternalDisplay = didExpandForExternalDisplay
        hideAsAsked()
        if wasHeldByExternalDisplay, menuBarEngine.isArrangementValid, !environment.isAccessibilityMissing() {
            wasExpandedForExternalDisplayBeforeLock = true
        }
    }

    // By the user or the lock screen. One that can't hide anything yet doesn't count.
    private func hideAsAsked() {
        if menuBarEngine.isArrangementValid, !environment.isAccessibilityMissing() { isHideAsked = true }
        collapseMenuBar()
    }

    private func setupCollapseSupervisor() {
        collapseSupervisor.hooks = CollapseSupervisor.Hooks(
            isUserBusy: { [weak self] in self.map { $0.isMouseInMenuBar || $0.isMouseInSeparateBar || $0.isMouseButtonDown || $0.isPickedIconInUse } ?? false },
            isHeldOpen: { [weak self] in
                guard let self, !self.didExpandForExternalDisplay || self.isHideOwedDespiteDisplay else { return true }
                // Asked when it's time to hide, so that is owed once Menu Bar Items closes.
                if self.isManagingItems { self.hidesAfterManaging = true }
                return self.isManagingItems
            },
            requestCollapse: { [weak self] in self?.collapseMenuBar() },
            startAutoCollapse: { [weak self] in self?.autoCollapseIfNeeded() },
            cancelAutoCollapse: { [weak self] in self?.timer?.invalidate() },
            // It doesn't run while a display holds the bar.
            isAutoCollapseOn: { [weak self] in Preferences.isAutoHide && self?.didExpandForExternalDisplay != true },
            updateArrow: { [weak self] in
                guard let self else { return }
                // Opened before it finished hiding, so a later hide isn't the shortcut's.
                if self.menuBarEngine.state == .expanded { self.announcesCollapse = false }
                self.updateExpandIcon()
            },
            didCollapse: { [weak self] in self?.didCollapseMenuBar() },
            didFailToCollapse: { [weak self] in self?.didFailToCollapseMenuBar() })
    }

    // Returns whether the bar was hidden, or about to be, before the change.
    @discardableResult
    private func invalidateNativeLayoutAfterEnvironmentChange() -> Bool {
        rememberHideDespiteDisplay()
        // The separator engine keeps its state below, and this one was only for
        // the picture.
        if isOpeningSeparateBar { collapseMenuBar() }
        // A capture or click in flight would wait on an answer that the
        // engine now drops, leaving the still image over a live bar.
        endHiddenItemsRequest()
        // Its icons may have moved or their app be gone, and a click in it goes
        // to where they were.
        let closesRow = isSeparateHiddenItemsBarVisible
        if closesRow {
            hiddenItemsBarController.hide()
            hiddenItemsSeparatorOverlayController.hide()
        }
        defer { if closesRow { updateExpandIcon() } }
        // The engine refreshes both sections independently: the always-hidden
        // section can still need a wider spacer while the ordinary one is open.
        let wasCollapsed = collapseSupervisor.layoutMayHaveChanged()
        if menuBarEngine is PresentationModeProviding {
            hideAlwaysHiddenSectionSoon()
        } else if wasCollapsed && Preferences.areSeparatorsHidden {
            // The separator engine keeps its section through a layout change
            // otherwise.
            menuBarEngine.updateAlwaysHiddenSection(enabled: Preferences.alwaysHiddenSectionEnabled, separatorHidden: true)
        }
        return wasCollapsed
    }

    // With separators hidden the section stays hidden in an open bar too. Not
    // right away: an app that just opened has no icon yet, and a restriction
    // put back before it's read would hide the icon until the next full read,
    // without the new-app question. In a bar that's about to hide again, the
    // collapse comes first and leaves nothing to do here.
    // Nor under the user's pointer: an icon being ⌘-dragged or clicked would
    // vanish.
    private func hideAlwaysHiddenSectionSoon(after delay: TimeInterval = CollapseSupervisor.settleDelay) {
        alwaysHiddenWorkItem?.cancel()
        guard Preferences.areSeparatorsHidden, Preferences.alwaysHiddenSectionEnabled else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.alwaysHiddenWorkItem = nil
            guard self.menuBarEngine.state == .expanded, !self.isManagingItems, !self.isPresenting,
                  !self.isExpandedForCommand, !self.isSuspendedForCommand else { return }
            guard Preferences.areSeparatorsHidden, Preferences.alwaysHiddenSectionEnabled else {
                self.commandDragSuspender?.resumeRestrictionAfterCommandDrag()
                return
            }
            if self.isMouseInMenuBar || self.isMouseButtonDown {
                return self.hideAlwaysHiddenSectionSoon(after: CollapseSupervisor.busyDelay)
            }
            if let suspender = self.commandDragSuspender, suspender.isCommandDragSuspended {
                suspender.resumeRestrictionAfterCommandDrag()
            } else {
                self.menuBarEngine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
            }
        }
        alwaysHiddenWorkItem = workItem
        environment.after(delay, workItem)
    }

    // Before a hide under way is cut short. Auto-collapse waits for the display, so
    // the user asked for this one.
    private func rememberHideDespiteDisplay() {
        if menuBarEngine.state == .calibrating { isHideOwedDespiteDisplay = didExpandForExternalDisplay }
    }

    private func applyExternalDisplayPreference(force: Bool = false, displaysChanged: Bool = false) {
        if Preferences.expandWhenExternalDisplayConnected && !environment.externalDisplays().isEmpty {
            if isScreenLocked && Preferences.collapseWhenLocked {
                wasExpandedForExternalDisplayBeforeLock = true
                return
            }
            // Due to hide, soon or once Menu Bar Items closes, counts as hidden.
            guard isCollapsedOrCollapsing || collapseSupervisor.isCollapsePending || isOpeningSeparateBar || force
                    || hidesAfterManaging else {
                // Nobody left it open if the hide at launch is still due, or ⌘ opened it.
                if !isLaunchHideOver || isExpandedForCommand {
                    wasOpenBeforeExternalDisplay = false
                    // A hide asked for earlier doesn't end this display's hold.
                    isHideAsked = false
                } else if !didExpandForExternalDisplay {
                    wasOpenBeforeExternalDisplay = true
                }
                didExpandForExternalDisplay = true
                timer?.invalidate()
                return
            }
            hidesAfterManaging = false
            // This may have stopped the hide at launch, which did no more than this.
            isLaunchHideOver = true
            didExpandForExternalDisplay = true
            wasOpenBeforeExternalDisplay = false
            expandMenubar(force: true)
        } else if didExpandForExternalDisplay {
            didExpandForExternalDisplay = false
            // Auto-collapse goes on where it was, if it's on.
            guard !wasOpenBeforeExternalDisplay else { return }
            hideUnlessManaging(afterSettling: displaysChanged)
        }
    }

    // Not under the icons being arranged in Menu Bar Items; then once it closes.
    private func hideUnlessManaging(afterSettling: Bool = false) {
        if isManagingItems {
            hidesAfterManaging = true
        } else if afterSettling {
            // The arrow is still where it was on the display that's gone.
            collapseSupervisor.collapseSoon()
        } else {
            collapseMenuBar()
        }
    }
    
    // Collapsing failed while the permission was missing; once it is granted,
    // hide straight away instead of waiting for the next click or relaunch.
    @objc private func handleAccessibilityPermissionChanged() {
        updateEmptyMenuBarMonitor()
        updateWindowClickMonitor()
        updateCommandKeyMonitor()
        guard MenuBarEngineFactory.usesNativeVisibility,
              accessibilityPermission.permissionWasRestored(
                isTrusted: !environment.isAccessibilityMissing()
              ) else { return }
        hideUnlessManaging()
    }

    private func restoreRemovedStatusItems() {
        // Cmd-dragging a status item off the bar is persisted by macOS via
        // autosaveName, leaving the app running but unreachable. These items are
        // the app's only UI, so they self-restore at launch.
        btnExpandCollapse.isVisible = true
        btnSeparate.isVisible = true
        // Create the engine now so one that does not use the separator (macOS 27
        // native hiding) takes it back out before it is ever drawn.
        _ = menuBarEngine
    }

    private func setupUI() {
        if let button = btnSeparate.button {
            button.image = self.imgIconLine
            button.setAccessibilityLabel("Separator".localized)
            button.toolTip = "Separator".localized
            button.target = self
            button.action = #selector(self.showContextMenuFromSeparator(sender:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        if let button = btnExpandCollapse.button {
            button.toolTip = Constant.appName
            button.target = self
            
            button.action = #selector(self.btnExpandCollapsePressed(sender:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityCustomActions(accessibilityActions())
        }
        
        btnExpandCollapse.autosaveName = environment.autosavePrefix + "hiddenbar_expandcollapse";
        btnSeparate.autosaveName = environment.autosavePrefix + "hiddenbar_separate";
        showArrow(opensBar: false)
    }
    
    // Pressing the arrow with VoiceOver only shows or hides the icons; the menu
    // needs a Control-click. These open it, and its entries that lead everywhere else.
    private func accessibilityActions() -> [NSAccessibilityCustomAction] {
        func action(_ name: String, _ run: @escaping (StatusBarController) -> Void) -> NSAccessibilityCustomAction {
            NSAccessibilityCustomAction(name: name.localized) { [weak self] in
                guard let self else { return false }
                // Not from inside the Accessibility request, which would wait.
                RunLoop.afterMainQueue { run(self) }
                return true
            }
        }
        var actions = [
            // Also what has no action of its own, such as profiles.
            action("Show Menu") { controller in
                if let button = controller.btnExpandCollapse.button { controller.showContextMenu(from: button) }
            },
            action("Manage Menu Bar Items…") { $0.openMenuBarItemManager() },
            action("Settings…") { $0.openPreferenceViewControllerIfNeeded() },
            action("Quit Tuckaway") { _ in NSApp.terminate(nil) },
        ]
        if Self.supportsHiddenIconSearch {
            actions.insert(action("Find Hidden Icon…") { $0.showHiddenIconSearch() }, at: 1)
        }
        return actions
    }

    @objc func btnExpandCollapsePressed(sender: NSStatusBarButton) {
        activeExpandCollapseFrame = sender.window?.frame
        activeStatusItemScreen = sender.window?.screen
        // An Accessibility press has no event of its own, and VoiceOver's keys
        // include Option; the resolver maps nil to .toggle.
        let event = environment.currentEvent().flatMap { event in
            ExpandCollapseActionResolver.isClick(event.type, inTitledWindow: event.window?.styleMask.contains(.titled) == true,
                                                 at: event.timestamp, lastPress: lastPress, now: environment.uptime()) ? event : nil
        }
        if let event { lastPress = event.timestamp }
        let liveFlags = environment.liveModifierFlags()
        let optionPressed = ExpandCollapseActionResolver.isOptionPressed(eventFlags: event?.modifierFlags, liveFlags: liveFlags)
        let controlPressed = (event?.modifierFlags.contains(.control) ?? false) || liveFlags.contains(.control)
        switch ExpandCollapseActionResolver.action(eventType: event?.type, optionPressed: optionPressed, controlPressed: controlPressed) {
        case .toggle:
            self.expandCollapseIfNeeded()
        case .contextMenu:
            // Control-right-click opens the menu; plain right-click toggles (#434).
            showContextMenu(from: sender)
        case .toggleSeparators:
            // Both option+left and option+right land here: separators toggle.
            self.showHideSeparatorsAndAlwayHideArea()
        }
    }

    @objc private func showContextMenuFromSeparator(sender: NSStatusBarButton) {
        showContextMenu(from: sender)
    }

    // Builds a brand-new NSMenu for every presentation rather than mutating
    // a reused one via a delegate callback (content changes on an
    // already-displayed-before NSMenu instance could leave its backing
    // window at a stale size until an unrelated redraw corrected it).
    //
    // Uses popUp(at:), not performClick(nil): this method is ITSELF called
    // from this same button's own action handler (a real click already in
    // progress). performClick(nil) here re-entered NSStatusBarButtonCell's
    // own sendAction dispatch, recursing into this handler again and
    // stack-overflowing (SIGSEGV, confirmed via crash report).
    //
    // Previously anchored at `button.bounds.maxY + 5` (5pt above the
    // button's TOP edge). For a menu-bar item that's essentially the
    // physical top of the screen, so once "Show Notch Items" made the menu
    // one row taller, that top row landed in the sliver above the visible
    // screen and AppKit showed its standard "content doesn't fit here"
    // scroll-indicator caret instead of rendering it - hovering over the
    // indicator scrolled the whole menu into view, which is what looked
    // like the item "appearing on hover". Anchoring at the button's BOTTOM
    // edge instead (y: 0, not bounds.maxY) keeps the menu entirely within
    // on-screen space, growing downward from below the button.
    private func showContextMenu(from button: NSStatusBarButton) {
        let menu = getContextMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: button)
    }
    
    @objc func showHideSeparatorsAndAlwayHideArea() {
        wasExpandedForExternalDisplayBeforeLock = false
        // The always-hidden separator isn't where it can hide anything. A hidden bar
        // opens below, which is an answer already.
        let isHidden = isCollapsed || isOpeningSeparateBar, wasHiding = isCollapsedOrCollapsing
        if !Preferences.areSeparatorsHidden, !isBtnAlwaysHiddenValidPosition, !isHidden { environment.beep() }
        Preferences.areSeparatorsHidden ? self.showSeparators() : self.hideSeparators()
        
        if isHidden { expandMenubar(force: true) }
        if wasHiding, !isCollapsedOrCollapsing { keepOpen() }
    }
    
    private func showSeparators() {
        Preferences.areSeparatorsHidden = false
        alwaysHiddenWorkItem?.cancel()
        alwaysHiddenWorkItem = nil
        
        if !self.isCollapsed {
            menuBarEngine.expand()
        }
        menuBarEngine.updateAlwaysHiddenSection(enabled: Preferences.alwaysHiddenSectionEnabled, separatorHidden: false)
        if !isExpandedForCommand && !isSuspendedForCommand {
            commandDragSuspender?.resumeRestrictionAfterCommandDrag()
        }
    }
    
    private func hideSeparators(stopsHide: Bool = true) {
        guard self.isBtnAlwaysHiddenValidPosition else {return}
        
        Preferences.areSeparatorsHidden = true
        alwaysHiddenWorkItem?.cancel()
        alwaysHiddenWorkItem = nil
        
        if stopsHide ? !isCollapsed : !isCollapsedOrCollapsing {
            menuBarEngine.expand()
        }
        menuBarEngine.updateAlwaysHiddenSection(enabled: Preferences.alwaysHiddenSectionEnabled, separatorHidden: true)
        if !isExpandedForCommand && !isSuspendedForCommand {
            commandDragSuspender?.resumeRestrictionAfterCommandDrag()
        }
    }
    
    // A shortcut with ⌘ in it, pressed over the menu bar: ⌘ alone just opened the
    // bar for dragging, and hiding it again isn't what was asked. Unless the separate
    // bar was open.
    func toggleFromShortcut() {
        isCommandFromShortcut = environment.liveModifierFlags().contains(.command)
        guard isExpandedForCommand, !didCommandCloseRow, !isCollapsed, !isPresenting else { return expandCollapseFromShortcut() }
        isExpandedForCommand = false
        wasExpandedForExternalDisplayBeforeLock = false
        keepOpen()
        if Preferences.areSeparatorsHidden && Preferences.alwaysHiddenSectionEnabled {
            hideAlwaysHiddenSectionSoon()
        } else {
            commandDragSuspender?.resumeRestrictionAfterCommandDrag()
        }
        VoiceOver.announce("Icons are shown".localized)
    }

    // Nothing on screen may answer a shortcut, so say what changed. The separate
    // bar speaks for itself when it opens, and hiding can take a moment or fail.
    private func expandCollapseFromShortcut() {
        guard !isToggle else { return }
        let wasPresenting = isPresenting, wasCollapsed = isCollapsed
        let wasShowingRow = isSeparateBarInUse
        announcesCollapse = !wasPresenting && !wasCollapsed
        expandCollapseIfNeeded()
        if wasPresenting {
            if !isPresenting { VoiceOver.announce("Presentation mode is off".localized) }
        } else if wasCollapsed, wasShowingRow {
            VoiceOver.announce("Icons are hidden".localized)
        } else if wasCollapsed, !isCollapsed {
            VoiceOver.announce("Icons are shown".localized)
        }
    }

    func expandCollapseIfNeeded() {
        //prevented rapid click cause icon show many in Dock
        if isToggle {return}
        isToggle = true
        hidesAfterManaging = false
        wasExpandedForExternalDisplayBeforeLock = false
        // A row opened by clicking stays until the next click.
        hoverRowLeaveTimer?.invalidate()
        // Without Accessibility the collapse below cannot hide anything; show
        // the preferences, which explain what is missing, rather than no-op.
        if !isCollapsed && environment.isAccessibilityMissing() {
            environment.showPreferences()
        }
        if isPresenting {
            // The arrow is the one icon left, so it ends presentation mode.
            togglePresentationMode()
        } else if isSeparateBarInUse {
            collapseMenuBar()
        } else if isCollapsed && usesSeparateHiddenItemsBar {
            showHiddenItemsBar()
        } else {
            // The separator is on the arrow's other side, so nothing can hide.
            // Check Your Setup says so.
            if !isCollapsed, !menuBarEngine.isArrangementValid { environment.beep() }
            if isCollapsed {
                expandMenubar()
            } else {
                hideAsAsked()
            }
        }
        environment.after(Self.rapidClickDelay, DispatchWorkItem { [weak self] in
            self?.isToggle = false
        })
    }

    // While Menu Bar Items is open, the always-hidden section is shown too, so
    // its icons can be listed and moved; the saved "hide separators" choice
    // comes back in endItemManagement().
    // Calls back with nil when the arrow isn't in the bar to measure.
    func prepareForItemManagement(completion: @escaping (MenuBarManagementLayout?) -> Void) {
        isManagingItems = true
        // It goes back to how the user left it, also after the lists are read again.
        if collapseSupervisor.isCollapsePending || isCollapsedOrCollapsing || isOpeningSeparateBar || isTemporarilyExpandedForConfigurationDrag {
            hidesAfterManaging = true
        }
        configurationDragCollapseWorkItem?.cancel()
        configurationDragCollapseWorkItem = nil
        isTemporarilyExpandedForConfigurationDrag = false
        rememberHideDespiteDisplay()
        alwaysHiddenWorkItem?.cancel()
        alwaysHiddenWorkItem = nil
        // Icons can't be moved while its restriction is held.
        if isPresenting { togglePresentationMode() }
        expandMenubar(force: true)
        // Asked for during a collapse, it starts once the expand cancels that.
        if isPresenting { togglePresentationMode() }
        if Preferences.alwaysHiddenSectionEnabled {
            menuBarEngine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            completion(self?.currentManagementLayout())
        }
    }

    func endItemManagement() {
        guard isManagingItems else { return }
        isManagingItems = false
        if !isExpandedForCommand && !isSuspendedForCommand {
            commandDragSuspender?.resumeRestrictionAfterCommandDrag()
        }
        if Preferences.alwaysHiddenSectionEnabled {
            menuBarEngine.updateAlwaysHiddenSection(enabled: true, separatorHidden: Preferences.areSeparatorsHidden)
        }
        if hidesAfterManaging {
            hidesAfterManaging = false
            collapseSupervisor.collapseSoon()
        }
        autoCollapseIfNeeded()
    }

    // Where the section boundaries are right now, without expanding. Moving an
    // item across them shifts Tuckaway's own items, so movers re-read this.
    func currentManagementLayout() -> MenuBarManagementLayout? {
        guard let expandCollapseFrame = btnExpandCollapse.button?.window?.frame else { return nil }
        let separatorFrame = MenuBarEngineFactory.usesNativeVisibility
            ? expandCollapseFrame
            : btnSeparate.button?.window?.frame
        guard let separatorFrame else { return nil }
        // The always-hidden separator has no width while it is out of the bar.
        let alwaysHiddenFrame = (btnAlwaysHidden?.button?.window?.frame).flatMap {
            Preferences.alwaysHiddenSectionEnabled && $0.width > 2 && $0.origin != .zero ? $0 : nil
        }
        return MenuBarManagementLayout(separatorFrame: separatorFrame, expandCollapseFrame: expandCollapseFrame,
                                       alwaysHiddenFrame: alwaysHiddenFrame, displays: MenuBarDisplayInventory.current())
    }
    
    private func collapseMenuBar() {
        timer?.invalidate()
        collapseSupervisor.cancelCollapseSoon()
        configurationDragCollapseWorkItem?.cancel()
        configurationDragCollapseWorkItem = nil
        isTemporarilyExpandedForConfigurationDrag = false
        alwaysHiddenWorkItem?.cancel()
        alwaysHiddenWorkItem = nil
        isExpandedForCommand = false
        isSuspendedForCommand = false
        hiddenItemsCaptureShieldController.hide()
        hiddenItemsBarController.hide()
        hiddenItemsSeparatorOverlayController.hide()
        endHiddenItemsRequest()
        guard menuBarEngine.isArrangementValid && !self.isCollapsed else {
            announcesCollapse = false
            // The separate bar shows the expanded arrow while it is open.
            updateExpandIcon()
            autoCollapseIfNeeded()
            return
        }

        // No display can come to hold it meanwhile: that stops the hide.
        collapseSupervisor.collapse { [weak self] in self?.isHideOwedDespiteDisplay = true }
    }

    // Nothing was hidden (the engine cannot hide on this system, or is waiting for
    // a permission), so show the bar as expanded, and restore the activation
    // policy in case the UI had already switched to collapsed.
    private func didFailToCollapseMenuBar() {
        announcesCollapse = false
        showArrow(opensBar: false)
        if Preferences.useFullStatusBarOnExpandEnabled {
            LiveInput.setAccessoryActivationPolicy()
        }
    }

    private func didCollapseMenuBar() {
        if announcesCollapse {
            announcesCollapse = false
            VoiceOver.announce("Icons are hidden".localized)
        }
        showArrow(opensBar: true)
        if Preferences.useFullStatusBarOnExpandEnabled {
            let keepFront = isPreferencesWindowVisible || NSApp.modalWindow != nil
            LiveInput.setAccessoryActivationPolicy(activate: keepFront ? nil : false)
        }
        rescueArrowIfSwallowed()
        revealUpdatedApps()
        // The collapse at launch is where "expand with an external display"
        // first applies. After that a collapse is the user's and wins until
        // the displays change; re-applying it here undid every collapse.
        if isLaunchHideOver || isHideAsked {
            isLaunchHideOver = true
            didExpandForExternalDisplay = false
        } else {
            finishLaunch()
        }
    }

    // The user stopped a hide, maybe the one at launch: nothing is owed any more.
    private func keepOpen() {
        collapseSupervisor.cancelCollapseSoon()
        collapseSupervisor.forgetFailures()
        isHideOwedDespiteDisplay = false
        finishLaunch()
        autoCollapseIfNeeded()
    }

    private func finishLaunch() {
        guard !isLaunchHideOver else { return }
        isLaunchHideOver = true
        applyExternalDisplayPreference()
    }

    // If collapsing hides the only control that can reopen the bar, undo it,
    // repair the saved order, and rebuild the two items. The decision is
    // MenuBarRescue's, so what counts as lost and when to stop repairing are
    // covered by tests.
    private func rescueArrowIfSwallowed() {
        DispatchQueue.main.async { [weak self] in self?.rescueArrow() }
    }

    private func rescueScreens(preferring displayID: CGDirectDisplayID? = nil) -> [MenuBarRescue.Screen] {
        let screens = NSScreen.withMenuBar
        let candidates: [NSScreen]
        if let displayID, let preferred = screens.first(where: { $0.displayID == displayID }) {
            candidates = [preferred]
        } else {
            candidates = screens
        }
        return candidates.map { screen in
            MenuBarRescue.Screen(
                frame: screen.frame,
                menuBarHeight: screen.menuBarHeight,
                safeAreaInsetsTop: screen.safeAreaInsets.top,
                auxiliaryTopRightAreaWidth: screen.auxiliaryTopRightArea?.width,
                auxiliaryTopLeftAreaWidth: screen.auxiliaryTopLeftArea?.width
            )
        }
    }

    func rescueArrow() {
        let arrowFrame = environment.arrowFrame(btnExpandCollapse)
        let preferredDisplay = arrowFrame == btnExpandCollapse.button?.window?.frame
            ? btnExpandCollapse.button?.window?.screen?.displayID
            : nil
        let action = MenuBarRescue.action(arrowFrame: arrowFrame,
                                          screens: rescueScreens(preferring: preferredDisplay),
                                          isLTR: StatusItemPositions.isLayoutLTR,
                                          isCollapsed: isCollapsed,
                                          repairsSoFar: arrowRescueCount)
        switch action {
        case .none:
            // Not before macOS has placed it: only a hidden bar with the arrow
            // in it shows that a repair worked, and the next loss is a new one.
            guard isCollapsed, let arrowFrame, arrowFrame.origin != .zero else { return }
            isArrowLost = false
            arrowRescueCount = 0
        case .giveUp:
            // First, or auto-collapse would hide the bar and lose the arrow
            // again, over and over.
            isArrowLost = true
            timer?.invalidate()
            expandMenubar()
            showArrowLostNotice()
        case .repair:
            arrowRescueCount += 1
            expandMenubar()
            StatusItemPositions.pullArrowInside()
            rebuildStatusItems()
        }
    }

    // Tuckaway keeps repairing a lost arrow on every launch, but that can leave
    // the user with an app they can't reach and no explanation. The panel names
    // the problem and offers the two ways out.
    private func showArrowLostNotice() {
        guard !arrowNotice.isVisible, !arrowNoticeDeclined else { return }
        // The arrow is off every screen here, so its window has no screen to
        // offer: show the panel on the main one instead.
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let arrowFrame = btnExpandCollapse.button?.window?.frame ?? .zero
        arrowNotice.show(below: arrowFrame, on: screen, actions: ArrowLostNoticeController.Actions(
            repair: { [weak self] in self?.repairArrowPosition() },
            openSettings: { PreferencesWindowController.shared.show(tab: .general) },
            quit: { NSApp.terminate(nil) },
            notNow: { [weak self] in self?.arrowNoticeDeclined = true }
        ))
    }

    // Puts the arrow back near the right side of the bar and rebuilds the
    // items, starting the repair count over. Shared by the panel above and
    // anything else that offers a repair.
    func repairArrowPosition() {
        arrowRescueCount = 0
        isArrowLost = false
        StatusItemPositions.pullArrowInside()
        rebuildStatusItems()
        autoCollapseIfNeeded()
    }

    // macOS forgets an item's saved position when it's removed, so a rebuilt
    // arrow lost the repaired one and came back anywhere.
    private func removeKeepingPosition(_ item: NSStatusItem) {
        let key = "NSStatusItem Preferred Position \(item.autosaveName ?? "")"
        let position = Preferences.store.object(forKey: key)
        environment.statusBar.removeStatusItem(item)
        if let position { Preferences.store.set(position, forKey: key) }
    }

    private func rebuildStatusItems() {
        removeKeepingPosition(btnExpandCollapse)
        removeKeepingPosition(btnSeparate)
        btnExpandCollapse = environment.statusBar.statusItem(withLength: NSStatusItem.variableLength)
        btnSeparate = environment.statusBar.statusItem(withLength: 1)
        setupUI()
        restoreRemovedStatusItems()
        if menuBarEngine is PresentationModeProviding {
            btnSeparate.isVisible = false
            menuBarEngine.invalidateLayout()
        } else {
            // The new separator has no width yet, in a bar that is now open.
            menuBarEngine.expand()
        }
        fitSpacersToState()
        updateHiddenCount()
    }

    private func expandMenubar(force: Bool = false) {
        activityReveal.forgetUpdated()
        collapseSupervisor.willExpand()
        configurationDragCollapseWorkItem?.cancel()
        configurationDragCollapseWorkItem = nil
        isTemporarilyExpandedForConfigurationDrag = false
        announcesCollapse = false
        guard self.isCollapsed || force else {return}
        if !isExpandedForCommand && !isSuspendedForCommand && alwaysHiddenWorkItem == nil {
            commandDragSuspender?.resumeRestrictionAfterCommandDrag()
        }
        hiddenItemsCaptureShieldController.hide()
        hiddenItemsBarController.hide()
        hiddenItemsSeparatorOverlayController.hide()
        endHiddenItemsRequest()
        menuBarEngine.expand()
        showArrow(opensBar: false)
        autoCollapseIfNeeded()
        
        if Preferences.useFullStatusBarOnExpandEnabled {
            LiveInput.setAccessoryActivationPolicy(activate: true)
        }
    }
    
    private func autoCollapseIfNeeded() {
        guard Preferences.isAutoHide else {return}
        guard !didExpandForExternalDisplay, !isArrowLost, !collapseSupervisor.isCollapsePending else { return }
        guard !isCollapsed || isSeparateHiddenItemsBarVisible else { return }

        startTimerToAutoHide()
    }

    private func startTimerToAutoHide() {
        timer?.invalidate()
        self.timer = environment.autoCollapseTimer(Preferences.numberOfSecondForAutoHide) { [weak self] in
            // The timer may have started just before a display came to hold the bar open.
            guard let self = self, Preferences.isAutoHide, !self.didExpandForExternalDisplay,
                  !self.isArrowLost, !self.collapseSupervisor.isCollapsePending else { return }
            // Collapsing mid-move would hide the icons being moved.
            if self.isManagingItems { return self.startTimerToAutoHide() }
            // Don't yank the bar shut mid-interaction. Preferences only needs the
            // same deferral when full-menu-bar activation could dismiss it (#170).
            if ExpandCollapseActionResolver.shouldDeferAutoCollapse(
                isMouseInMenuBar: self.isMouseInMenuBar || self.isMouseInSeparateBar || self.isPickedIconInUse,
                isMouseButtonDown: self.isMouseButtonDown,
                isPreferencesVisible: self.isPreferencesWindowVisible || NSApp.modalWindow != nil,
                usesFullMenuBar: Preferences.useFullStatusBarOnExpandEnabled
            ) {
                self.startTimerToAutoHide()
            } else {
                self.collapseMenuBar()
            }
        }
    }
    
    // A menu item whose action is this controller's: the four lines every entry
    // below needs, once.
    private func menuItem(_ title: String, action: Selector, key: String = "",
                          isOn: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let isOn { item.state = isOn ? .on : .off }
        return item
    }

    // Built fresh on every call (see showContextMenu(from:)), so every field
    // below reflects state as of THIS presentation - no separate "patch the
    // title after the fact" step is needed for the auto-collapse item.
    func getContextMenu() -> NSMenu {
        let menu = NSMenu()

        // Notch overflow menu item (only on notch Macs, and only when enabled)
        if NotchOverflowController.hasNotch && Preferences.notchOverflowEnabled {
            menu.addItem(menuItem("Show Notch Items".localized, action: #selector(showNotchOverflow)))
            menu.addItem(NSMenuItem.separator())
        }

        if Preferences.didShowMacOS27HideUnavailableNotice && !MenuBarEngineFactory.usesNativeVisibility {
            menu.addItem(menuItem("Hiding unavailable on macOS 27 - Learn more".localized,
                                  action: #selector(openMacOS27Notice)))
            menu.addItem(NSMenuItem.separator())
        }

        if Self.supportsHiddenIconSearch {
            menu.addItem(menuItem("Find Hidden Icon…".localized, action: #selector(showHiddenIconSearch)))
        }

        if menuBarEngine is ProfileApplying {
            menu.addItem(profilesMenuItem())
        }

        if let undo = activeNewAppUndo {
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: undo.bundle).first
            let name = app?.localizedName ?? undo.bundle
            let format = undo.undoesToKeepVisible ? "Undo: keep %@ visible" : "Undo: hide %@"
            menu.addItem(NSMenuItem.separator())
            menu.addItem(menuItem(String(format: format.localized, name), action: #selector(undoNewAppAnswer)))
        }

        if Self.supportsPresentationMode {
            menu.addItem(menuItem("Presentation Mode".localized, action: #selector(togglePresentationMode),
                                  isOn: isPresenting))
        }

        menu.addItem(menuItem("Auto-collapse".localized, action: #selector(toggleAutoHide), key: "t",
                              isOn: Preferences.isAutoHide))
        // The title asks for the opposite of what is on, so the menu says what a
        // click will do.
        menu.addItem(menuItem(Preferences.areSeparatorsHidden ? "Show separators".localized : "Hide separators".localized,
                              action: #selector(showHideSeparatorsAndAlwayHideArea), key: "s"))

        menu.addItem(NSMenuItem.separator())
        menu.addItem(menuItem("Manage Menu Bar Items…".localized, action: #selector(openMenuBarItemManager)))

        #if HIDDENBAR_NATIVE_VISIBILITY
        if Updater.isSupported {
            // Not this controller's action: the updater's.
            let updateItem = NSMenuItem(title: "Check for Updates…".localized, action: #selector(Updater.checkForUpdates), keyEquivalent: "")
            updateItem.target = Updater.shared
            menu.addItem(updateItem)
        }
        #endif

        menu.addItem(menuItem("Settings…".localized, action: #selector(openPreferenceViewControllerIfNeeded), key: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Tuckaway".localized, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        return menu
    }

    // Polls while either option is on; each tick decides from the bar's
    // state, so collapsing and expanding need no hooks of their own.
    // Polls only while there is something to notice or to end.
    @objc private func updateActivityReveal() {
        guard menuBarEngine is ActivityRevealing else { return }
        guard isCollapsed, !isPresenting,
              Preferences.revealIconsOnActivity || (Preferences.revealUpdatedApps && activityReveal.isRevealing) else {
            activityRevealTimer?.invalidate()
            activityRevealTimer = nil
            checkActivity()
            return
        }
        guard activityRevealTimer == nil else { return }
        let timer = Timer(timeInterval: ActivityRevealMonitor.pollInterval, repeats: true) { [weak self] _ in
            self?.checkActivity()
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        activityRevealTimer = timer
    }

    var isWatchingActivity: Bool { activityRevealTimer != nil }

    private func checkActivity() {
        guard let revealer = menuBarEngine as? ActivityRevealing else { return }
        let isWatching = (Preferences.revealIconsOnActivity || Preferences.revealUpdatedApps) && isCollapsed && !isPresenting
        let watching = isWatching ? (Preferences.revealIconsOnActivity ? revealer.appsWatchedForActivity : []) : nil
        activityReveal.tick(watching: watching) { [weak revealer] apps in
            revealer?.setRevealedApps(apps)
        }
        // The last updated app's time is up.
        if activityRevealTimer != nil, !Preferences.revealIconsOnActivity, !activityReveal.isRevealing { updateActivityReveal() }
    }

    // The number sits on the trailing side of the arrow; VoiceOver reads the
    // button's accessibility label, which includes the count when shown.
    @objc private func updateHiddenCount() {
        guard let button = btnExpandCollapse.button else { return }
        let count = (menuBarEngine as? HiddenSectionPeeking)?.hiddenItems.count ?? 0
        let title = HiddenIconCount.title(count: count, collapsed: isCollapsed,
                                          enabled: Preferences.showHiddenIconCount && menuBarEngine is HiddenSectionPeeking)
        if button.title != title {
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            button.title = title
        }
        updateExpandAccessibilityLabel()
    }

    // Adds or removes spacer items to match the setting. macOS remembers each
    // one's place by its autosave name, so a spacer comes back where it was.
    private func updateSpacers() {
        let count = Preferences.spacerCount
        while spacerItems.count > count {
            removeKeepingPosition(spacerItems.removeLast())
        }
        while spacerItems.count < count {
            let item = environment.statusBar.statusItem(withLength: CGFloat(Preferences.spacerWidth.rawValue))
            item.autosaveName = environment.autosavePrefix + MenuBarSpacers.autosaveName(spacerItems.count + 1)
            item.button?.setAccessibilityLabel("Spacer".localized)
            spacerItems.append(item)
        }
        fitSpacersToState()
    }

    @objc private func fitSpacersToState() {
        guard !spacerItems.isEmpty else { return }
        let arrowFrame = btnExpandCollapse.button?.window?.frame
        let arrowScreenFrame = MenuBarOrder.screenFrame(for: btnExpandCollapse, frame: arrowFrame)
        let spacerFrames: [(frame: CGRect, screenFrame: CGRect?)] = spacerItems.map { item in
            let frame = item.button?.window?.frame ?? .zero
            return (frame: frame, screenFrame: MenuBarOrder.screenFrame(for: item, frame: frame))
        }
        let lengths = MenuBarSpacers.lengths(
            spacerFrames: spacerFrames,
            arrowFrame: arrowFrame,
            arrowScreenFrame: arrowScreenFrame,
            isLTR: NSApp.userInterfaceLayoutDirection == .leftToRight,
            collapsed: MenuBarEngineFactory.usesNativeVisibility && isCollapsed,
            width: Preferences.spacerWidth)
        for (item, length) in zip(spacerItems, lengths) {
            Self.applySpacerLength(length, to: item)
        }
    }

    static func applySpacerLength(_ length: CGFloat, to item: NSStatusItem) {
        if item.length != length {
            item.length = length
        }
        let accessible = length > 0
        item.button?.setAccessibilityElement(accessible)
        item.button?.cell?.setAccessibilityElement(accessible)
    }

    // Every launch records the app's version; one that changed since the last
    // launch shows for a moment if that option is on (#28). Apps running when
    // Tuckaway starts are recorded too, so their next update is noticed.
    // NSWorkspace doesn't post didLaunch or didTerminate for apps with
    // LSUIElement, which is nearly every menu-bar app (seen on 27.2: a new
    // app's icon went unnoticed until the next expand). Its running
    // applications change for every app, so watch those instead.
    private func observeRunningApplications() {
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, change in
            let launched = change.kind == .insertion ? change.newValue ?? [] : []
            DispatchQueue.main.async { self?.runningApplicationsChanged(launched: launched) }
        }
    }

    struct LaunchedApp {
        let activationPolicy: NSApplication.ActivationPolicy
        let isTerminated: Bool
        let bundleIdentifier: String?
        let bundleURL: URL?

        init(_ app: NSRunningApplication) {
            activationPolicy = app.activationPolicy
            isTerminated = app.isTerminated
            bundleIdentifier = app.bundleIdentifier
            bundleURL = app.bundleURL
        }

        init(activationPolicy: NSApplication.ActivationPolicy, isTerminated: Bool = false,
             bundleIdentifier: String?, bundleURL: URL?) {
            self.activationPolicy = activationPolicy
            self.isTerminated = isTerminated
            self.bundleIdentifier = bundleIdentifier
            self.bundleURL = bundleURL
        }
    }

    // Only apps that AccessibilityMenuBarInventory and MenuBarLayoutResolver can
    // actually classify need the bar re-read. MenuBarAgent is kept so a crash/restart
    // still re-applies hiding.
    static func mayOwnNewMenuBarIcon(_ app: LaunchedApp, ownBundleIdentifier: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard app.activationPolicy != .prohibited,
              !app.isTerminated,
              app.bundleURL?.pathExtension == "app",
              let bundle = app.bundleIdentifier,
              bundle != ownBundleIdentifier,
              bundle != "com.apple.controlcenter"
        else { return false }
        return true
    }

    func runningApplicationsChanged(launched: [NSRunningApplication]) {
        applyAppTriggeredProfile()
        dropQuestionsAboutQuitApps()
        hiddenSectionPeeker?.leaveOutQuitApps {
            // In one go: asking for each app took over 20 ms for a full bar.
            Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }
        let launched = launched.filter { Self.mayOwnNewMenuBarIcon(LaunchedApp($0)) }
        guard !launched.isEmpty else { return }
        let updated = recordVersions(of: launched)
        if menuBarEngine is PresentationModeProviding {
            let reporter = menuBarEngine as? HiddenAppReporting
            let needsFreshLayout = launched.contains { app in
                guard let bundle = app.bundleIdentifier else { return true }
                return reporter?.hasCachedSection(for: bundle) != true
            }
            if needsFreshLayout {
                if invalidateNativeLayoutAfterEnvironmentChange() { activityReveal.updated(updated) }
            } else if !updated.isEmpty, menuBarEngine.state.isCollapsedOrCollapsing {
                activityReveal.updated(updated)
                if menuBarEngine.state == .collapsed { revealUpdatedApps() }
            }
            // The question went when the app quit, and no read brings it back.
            if !needsFreshLayout { newAppReporter?.reportUndecidedApps(among: Set(launched.compactMap(\.bundleIdentifier))) }
        }
        applyScheduledProfile()
    }

    // Returns the ones that were seen before with another version.
    @discardableResult
    private func recordVersions(of apps: [NSRunningApplication]) -> [String] {
        guard menuBarEngine is ActivityRevealing else { return [] }
        var versions = AppVersions(known: Preferences.store.dictionary(forKey: Self.appVersionsKey) as? [String: String] ?? [:])
        var updated: [String] = []
        for app in apps {
            // Read directly: Bundle(url:) caches by path for the life of the process, so an
            // app updated in place would keep reporting its old version.
            guard let bundle = app.bundleIdentifier, bundle != Bundle.main.bundleIdentifier, let url = app.bundleURL,
                  let version = AppVersions.version(of: CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any])
            else { continue }
            if versions.launched(bundle, version: version) { updated.append(bundle) }
        }
        Preferences.store.set(versions.known, forKey: Self.appVersionsKey)
        return updated
    }

    private func revealUpdatedApps() {
        guard Preferences.revealUpdatedApps else { return activityReveal.forgetUpdated() }
        // Nothing shows while presenting; its few seconds start afterwards.
        guard !isPresenting else { return }
        guard let revealer = menuBarEngine as? ActivityRevealing, let apps = activityReveal.barDidHide() else { return }
        revealer.setRevealedApps(apps)
        updateActivityReveal()
    }

    private static let appVersionsKey = "knownAppVersions"

    // Tuckaway itself in front (Settings) keeps the previous app shown.
    private func updateActiveAppIcon(_ app: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) {
        guard let shower = menuBarEngine as? ActiveAppShowing else { return }
        guard Preferences.showActiveAppIcon else { return shower.setActiveApp(nil) }
        if let app, app.bundleIdentifier != Bundle.main.bundleIdentifier {
            shower.setActiveApp(app.bundleIdentifier)
        }
    }

    @objc func updateAutoHide() {
        updateActiveAppIcon()
        updateActivityReveal()
        updateSpacers()
        updateHiddenCount()
        updateConfigurationDragMonitor()
        updateHoverMonitor()
        updateEmptyMenuBarMonitor()
        updateScrollMonitor()
        updateWindowClickMonitor()
        if !usesSeparateHiddenItemsBar {
            hiddenItemsCaptureShieldController.hide()
            hiddenItemsBarController.hide()
            hiddenItemsSeparatorOverlayController.hide()
            updateExpandIcon()
        }
        // Any preference posts this; only a change to this one should expand,
        // or toggling something else would undo the user's collapse.
        if Preferences.expandWhenExternalDisplayConnected != appliedExpandWhenExternalDisplay {
            appliedExpandWhenExternalDisplay = Preferences.expandWhenExternalDisplayConnected
            wasExpandedForExternalDisplayBeforeLock = false
            applyExternalDisplayPreference()
        }
        autoCollapseIfNeeded()
    }

    @objc private func updateExpandIcon() {
        showArrow(opensBar: isCollapsed)
    }

    // The separate bar shows the arrow that hides while the menu bar itself stays
    // hidden, so the label follows the arrow rather than the engine.
    private func showArrow(opensBar: Bool) {
        arrowOpensBar = opensBar
        btnExpandCollapse.button?.image = opensBar ? Assets.expandImage : Assets.collapseImage
        updateExpandAccessibilityLabel()
    }

    @objc private func updateExpandAccessibilityLabel() {
        guard let button = btnExpandCollapse.button else { return }
        var label = (arrowOpensBar ? "Show hidden icons" : "Hide icons").localized
        if didCreateMenuBarEngine && isPresenting {
            label = "Presentation Mode".localized
        } else if arrowOpensBar, !button.title.isEmpty, let count = (menuBarEngine as? HiddenSectionPeeking)?.hiddenItems.count, count > 0 {
            label += ", " + (count == 1 ? "1 icon".localized : String(format: "%d icons".localized, count))
        }
        button.setAccessibilityLabel(label)
    }

    @objc private func handleLegacyHideUnavailable() {
        didFailToCollapseMenuBar()
        timer?.invalidate()
        hoverDwellTimer?.invalidate()
    }

    @objc func openMacOS27Notice() {
        guard let url = URL(string: "https://github.com/Bruno-Alumn/Tuckaway/releases/latest") else { return }
        NSWorkspace.shared.open(url)
    }
    
    @objc func openPreferenceViewControllerIfNeeded() {
        PreferencesWindowController.shared.show(tab: .general)
    }

    @objc func openMenuBarItemManager() {
        PreferencesWindowController.shared.show(tab: .items)
    }

    @objc func showNotchOverflow() {
        notchOverflowController.showOverflowMenuFromSeparator(near: btnExpandCollapse) { [weak self] in self?.isHiding($0) == true }
    }

    func isHiding(_ app: String) -> Bool {
        (menuBarEngine as? HiddenAppReporting)?.isHiding(app) == true
    }
    
    @objc func toggleAutoHide() {
        Preferences.isAutoHide.toggle()
    }
}


//MARK: - Configuration drag support
extension StatusBarController {
    // Only the separate hidden-items bar needs to see drags, and this monitor
    // sees every left drag in every app, so install it only while that's on.
    // On macOS 27 a ⌘-drag works the same with or without that bar.
    // Global monitors already run on the main thread.
    private func updateConfigurationDragMonitor() {
        updateCommandKeyMonitor()
        if usesSeparateHiddenItemsBar && !MenuBarEngineFactory.usesNativeVisibility {
            guard configurationDragMonitor == nil else { return }
            configurationDragMonitor = environment.addGlobalMonitor([.leftMouseDragged, .leftMouseUp]) { [weak self] event in
                self?.handleConfigurationDragEvent(event)
            }
        } else {
            if let configurationDragMonitor {
                environment.removeMonitor(configurationDragMonitor)
                self.configurationDragMonitor = nil
            }
            configurationDragCollapseWorkItem?.cancel()
            configurationDragCollapseWorkItem = nil
            isTemporarilyExpandedForConfigurationDrag = false
        }
    }

    private var commandDragSuspender: CommandDragSuspending? {
        menuBarEngine as? CommandDragSuspending
    }

    // On macOS 27 the restriction that hides icons while collapsed also stops
    // the visible ones from being ⌘-dragged, and expanding once the drag has
    // begun is too late for it. So holding ⌘ with the pointer over the menu bar
    // expands first, whether ⌘ goes down over the bar or the pointer arrives
    // with it held. Once ⌘ and the mouse are both released it collapses again,
    // as soon as the pointer leaves the bar, even with auto-collapse off: the
    // user never asked for it to stay open.
    //
    // Pointer moves are only watched while ⌘ is held: a monitor for them runs on
    // every move in every app, all day.
    private func updateCommandKeyMonitor() {
        // Without Accessibility macOS doesn't report ⌘ (and nothing can be
        // hidden), so the monitors come and go with it.
        guard MenuBarEngineFactory.usesNativeVisibility, !environment.isAccessibilityMissing() else {
            commandKeyMonitors.forEach(environment.removeMonitor)
            commandKeyMonitors = []
            if isExpandedForCommand || isSuspendedForCommand {
                isExpandedForCommand = false
                isSuspendedForCommand = false
                commandDragSuspender?.resumeRestrictionAfterCommandDrag()
            }
            return watchPointer(false)
        }
        guard commandKeyMonitors.isEmpty else { return }
        let handle: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            if event.type == .flagsChanged { self.watchPointer(event.modifierFlags.contains(.command)) }
            self.handleCommandKeyEvent(event)
        }
        // A global monitor doesn't see Tuckaway's own events, and ⌘ can go down
        // while its Settings window is in front, or a ⌘-drag can end over one
        // of Tuckaway's status items.
        commandKeyMonitors = [
            environment.addGlobalMonitor([.flagsChanged, .leftMouseUp], handle),
            environment.addLocalMonitor([.flagsChanged, .leftMouseUp]) { handle($0); return $0 },
        ].compactMap { $0 }
    }

    private func watchPointer(_ isWatching: Bool) {
        if isWatching {
            guard commandPointerMonitor == nil else { return }
            commandPointerMonitor = environment.addGlobalMonitor(.mouseMoved) { [weak self] event in
                guard let self else { return }
                // A missed key-up (secure input, say) must not leave this on.
                guard event.modifierFlags.contains(.command) else {
                    self.isCommandFromShortcut = false
                    self.watchPointer(false)
                    if (self.isExpandedForCommand || self.isSuspendedForCommand) && !self.isMouseButtonDown {
                        self.finishCommandDrag()
                    }
                    return
                }
                self.handleCommandKeyEvent(event)
            }
        } else if let commandPointerMonitor {
            environment.removeMonitor(commandPointerMonitor)
            self.commandPointerMonitor = nil
        }
    }

    private func finishCommandDrag() {
        let wasExpandedForCommand = isExpandedForCommand
        isExpandedForCommand = false
        isSuspendedForCommand = false
        if wasExpandedForCommand {
            // The user had hidden it.
            if isManagingItems {
                hidesAfterManaging = true
                commandDragSuspender?.resumeRestrictionAfterCommandDrag()
            } else if !isCollapsed {
                collapseSupervisor.collapseSoon(after: 1)
                if Preferences.areSeparatorsHidden && Preferences.alwaysHiddenSectionEnabled {
                    // If an external display holds the bar open so the collapse
                    // above skips, still re-apply Always Hidden once settled.
                    hideAlwaysHiddenSectionSoon()
                } else {
                    commandDragSuspender?.resumeRestrictionAfterCommandDrag()
                }
            } else {
                commandDragSuspender?.resumeRestrictionAfterCommandDrag()
            }
        } else {
            if Preferences.areSeparatorsHidden && Preferences.alwaysHiddenSectionEnabled {
                hideAlwaysHiddenSectionSoon()
            } else {
                commandDragSuspender?.resumeRestrictionAfterCommandDrag()
            }
        }
    }

    func handleCommandKeyEvent(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if !flags.contains(.command) { isCommandFromShortcut = false }
        if isExpandedForCommand || isSuspendedForCommand {
            guard event.type != .mouseMoved, !flags.contains(.command),
                  event.type == .leftMouseUp || !isMouseButtonDown
            else { return }
            finishCommandDrag()
            return
        }
        guard !isCommandFromShortcut, event.type != .leftMouseUp, ExpandCollapseActionResolver.isOnlyCommand(flags),
              isMouseInMenuBar, !isMouseButtonDown, !isPresenting
        else { return }
        if isCollapsedOrCollapsing {
            rememberHideDespiteDisplay()
            isExpandedForCommand = true
            didCommandCloseRow = isSeparateBarInUse
            commandDragSuspender?.suspendRestrictionForCommandDrag()
            expandMenubar(force: true)
        } else if !isManagingItems, commandDragSuspender?.isHoldingRestriction == true {
            alwaysHiddenWorkItem?.cancel()
            alwaysHiddenWorkItem = nil
            isSuspendedForCommand = true
            commandDragSuspender?.suspendRestrictionForCommandDrag()
        }
    }

    func handleConfigurationDragEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            // Only a ⌘-drag in the menu bar rearranges icons; elsewhere it's
            // just a window or a selection.
            guard event.modifierFlags.contains(.command), isMouseInMenuBar else { return }
            temporarilyExpandForConfigurationDragIfNeeded()
        case .leftMouseUp:
            collapseAfterConfigurationDragIfNeeded()
        default:
            break
        }
    }

    private func temporarilyExpandForConfigurationDragIfNeeded() {
        // The next icon, dragged before the bar hid after the last one: hiding now
        // would move it under the pointer. Letting go starts the wait again.
        if isTemporarilyExpandedForConfigurationDrag {
            configurationDragCollapseWorkItem?.cancel()
            configurationDragCollapseWorkItem = nil
        }
        guard usesSeparateHiddenItemsBar,
              !Preferences.areSeparatorsHidden,
              isCollapsed || isOpeningSeparateBar else { return }
        configurationDragCollapseWorkItem?.cancel()
        configurationDragCollapseWorkItem = nil
        endHiddenItemsRequest()
        hiddenItemsCaptureShieldController.hide()
        hiddenItemsBarController.hide()
        hiddenItemsSeparatorOverlayController.hide()
        menuBarEngine.expand()
        isTemporarilyExpandedForConfigurationDrag = true
        showArrow(opensBar: false)
    }

    private func collapseAfterConfigurationDragIfNeeded() {
        guard isTemporarilyExpandedForConfigurationDrag else { return }
        configurationDragCollapseWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.configurationDragCollapseWorkItem = nil
            guard self.isTemporarilyExpandedForConfigurationDrag else { return }
            self.isTemporarilyExpandedForConfigurationDrag = false
            if self.isManagingItems {
                self.hidesAfterManaging = true
                return
            }
            guard !self.didExpandForExternalDisplay || self.isHideOwedDespiteDisplay else { return }
            self.collapseMenuBar()
        }
        configurationDragCollapseWorkItem = workItem
        environment.after(0.4, workItem)
    }
}

//MARK: - Separate hidden items bar
extension StatusBarController {
    private enum SeparateBarTiming {
        static let shieldSettleDelay: TimeInterval = 0.04
        static let captureDelay: TimeInterval = 0.08
        static let showDelayAfterCollapse: TimeInterval = 0.16
    }

    private func expandHiddenItemsBar() {
        guard isCollapsed else { return }
        guard menuBarEngine.isArrangementValid else {
            restoreInlineMenuBarAfterInvalidSeparatePosition()
            return
        }
        guard canCaptureScreenForSeparatePanel() else {
            expandMenubar()
            return
        }
        guard let geometry = currentExpandCollapseGeometry() else { return }

        timer?.invalidate()
        let request = startHiddenItemsRequest()
        isOpeningSeparateBar = true
        hiddenItemsCaptureShieldController.show(
            on: geometry.screen,
            near: geometry.frame,
            covering: btnSeparate.button?.window?.frame
        )

        environment.after(SeparateBarTiming.shieldSettleDelay, DispatchWorkItem { [weak self] in
            guard let self, request == self.hiddenItemsRequest else { return }
            guard self.usesSeparateHiddenItemsBar else {
                self.restoreInlineMenuBarAfterInvalidSeparatePosition()
                return
            }
            self.menuBarEngine.expand()
            self.showArrow(opensBar: false)

            self.environment.after(SeparateBarTiming.captureDelay, DispatchWorkItem { [weak self] in
                guard let self, request == self.hiddenItemsRequest else { return }
                guard self.usesSeparateHiddenItemsBar,
                      let capture = self.environment.hiddenItemsCapture?() ?? self.captureExpandedHiddenItems() else {
                    self.restoreInlineMenuBarAfterInvalidSeparatePosition()
                    return
                }

                self.menuBarEngine.collapse { [weak self] result in
                    guard let self, request == self.hiddenItemsRequest else { return }
                    guard case .collapsed = result else {
                        self.restoreInlineMenuBarAfterInvalidSeparatePosition()
                        return
                    }
                    if Preferences.useFullStatusBarOnExpandEnabled {
                        let keepFront = self.isPreferencesWindowVisible || NSApp.modalWindow != nil
                        LiveInput.setAccessoryActivationPolicy(activate: keepFront ? nil : false)
                    }
                    self.environment.after(SeparateBarTiming.showDelayAfterCollapse, DispatchWorkItem { [weak self] in
                        guard let self, request == self.hiddenItemsRequest else { return }
                        self.isOpeningSeparateBar = false
                        self.hiddenItemsCaptureShieldController.hide()
                        guard self.usesSeparateHiddenItemsBar && self.menuBarEngine.isArrangementValid else {
                            self.restoreInlineMenuBarAfterInvalidSeparatePosition()
                            return
                        }
                        let coveredCapture = self.captureByCoveringItemsStillVisibleInMenuBar(capture)
                        self.hiddenItemsBarController.show(capture: coveredCapture, menuProvider: { [weak self] in
                            self?.hiddenItemMenu(for: $0)
                        }) { [weak self] sourceX in
                            self?.activateHiddenItem(atSourceX: sourceX, from: coveredCapture)
                        }
                        self.announceSeparateBar()
                        self.hiddenItemsSeparatorOverlayController.show(
                            frame: coveredCapture.menuBarOverlayFrame,
                            separatorFrame: coveredCapture.separatorFrame,
                            prefersDarkBackground: coveredCapture.prefersDarkBackground
                        )
                        self.showArrow(opensBar: false)
                        self.autoCollapseIfNeeded()
                    })
                }
            })
        })
    }

    private func canCaptureScreenForSeparatePanel() -> Bool {
        environment.canCaptureScreen()
    }

    func restoreInlineMenuBarAfterInvalidSeparatePosition() {
        timer?.invalidate()
        endHiddenItemsRequest()
        hiddenItemsCaptureShieldController.hide()
        hiddenItemsBarController.hide()
        hiddenItemsSeparatorOverlayController.hide()
        menuBarEngine.expand()
        showArrow(opensBar: false)
        // Without a separate bar this is an ordinary open bar, which hides on time.
        autoCollapseIfNeeded()
        if Preferences.useFullStatusBarOnExpandEnabled {
            LiveInput.setAccessoryActivationPolicy(activate: true)
        }
    }

    private func captureExpandedHiddenItems() -> HiddenItemsBarCapture? {
        guard let windowList = menuBarWindowList() else { return nil }
        for screen in preferredCaptureScreens() {
            guard let separatorQuartzRect = statusItemQuartzRect(named: "hiddenbar_separate", statusItem: btnSeparate, from: windowList, on: screen),
                  let expandCollapseQuartzRect = statusItemQuartzRect(named: "hiddenbar_expandcollapse", statusItem: btnExpandCollapse, from: windowList, on: screen)
            else { continue }
            let items = captureVisibleHiddenSectionItems(
                from: windowList,
                separatorQuartzRect: separatorQuartzRect,
                expandCollapseQuartzRect: expandCollapseQuartzRect,
                on: screen
            )
            if !items.isEmpty {
                let separatorFrame = appKitRectFromQuartzRect(separatorQuartzRect, on: screen)
                return HiddenItemsBarCapture(
                    items: items,
                    screen: screen,
                    separatorFrame: separatorFrame,
                    menuBarOverlayFrame: menuBarOverlayFrame(for: separatorFrame, covering: [], on: screen),
                    prefersDarkBackground: prefersDarkBackground(for: items)
                )
            }
        }
        return nil
    }

    private func captureVisibleHiddenSectionItems(from windowList: [[String: Any]], separatorQuartzRect: CGRect, expandCollapseQuartzRect: CGRect, on screen: NSScreen) -> [HiddenItemsBarItem] {
        // Only items in the hidden section are captured; the visible ones are
        // skipped before the (main-thread) window capture.
        windowList.compactMap { info -> HiddenItemsBarItem? in
            guard let windowNumber = info[kCGWindowNumber as String] as? Int,
                  let quartzRect = visibleMenuBarItemQuartzRect(from: info, on: screen),
                  MenuBarCoordinateSpace.isInHiddenSection(quartzRect, separator: separatorQuartzRect,
                                                           expandCollapse: expandCollapseQuartzRect),
                  let image = CGWindowListCreateImage(
                    .null,
                    [.optionIncludingWindow],
                    CGWindowID(windowNumber),
                    [.boundsIgnoreFraming, .bestResolution]
                  )
            else { return nil }
            let appKitRect = appKitRectFromQuartzRect(quartzRect, on: screen)
            return HiddenItemsBarItem(
                image: NSImage(cgImage: image, size: appKitRect.size),
                sourceRect: appKitRect,
                windowNumber: windowNumber,
                name: info[kCGWindowOwnerName as String] as? String,
                bundleIdentifier: (info[kCGWindowOwnerPID as String] as? pid_t)
                    .flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
            )
        }
        .sorted { $0.sourceRect.minX < $1.sourceRect.minX }
    }

    private func captureByCoveringItemsStillVisibleInMenuBar(_ capture: HiddenItemsBarCapture) -> HiddenItemsBarCapture {
        guard let windowList = menuBarWindowList() else { return capture }
        let visibleRectsByWindowNumber = Dictionary(uniqueKeysWithValues: windowList.compactMap { info -> (Int, CGRect)? in
            guard let windowNumber = info[kCGWindowNumber as String] as? Int,
                  let quartzRect = visibleMenuBarItemQuartzRect(from: info, on: capture.screen)
            else { return nil }
            return (windowNumber, appKitRectFromQuartzRect(quartzRect, on: capture.screen))
        })
        let visibleCapturedRects = capture.items.compactMap { visibleRectsByWindowNumber[$0.windowNumber] }
        guard !visibleCapturedRects.isEmpty else { return capture }
        return HiddenItemsBarCapture(
            items: capture.items,
            screen: capture.screen,
            separatorFrame: capture.separatorFrame,
            menuBarOverlayFrame: menuBarOverlayFrame(
                for: capture.separatorFrame,
                covering: visibleCapturedRects,
                on: capture.screen
            ),
            prefersDarkBackground: capture.prefersDarkBackground
        )
    }

    private func prefersDarkBackground(for items: [HiddenItemsBarItem]) -> Bool {
        var luminanceTotal: CGFloat = 0
        var sampleCount: CGFloat = 0
        for item in items {
            guard let cgImage = item.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let bitmap = NSBitmapImageRep(cgImage: cgImage)
            let xStep = max(1, bitmap.pixelsWide / 8)
            let yStep = max(1, bitmap.pixelsHigh / 8)
            stride(from: 0, to: bitmap.pixelsWide, by: xStep).forEach { x in
                stride(from: 0, to: bitmap.pixelsHigh, by: yStep).forEach { y in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.alphaComponent > 0.2 else { return }
                    luminanceTotal += 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
                    sampleCount += 1
                }
            }
        }
        guard sampleCount > 0 else { return false }
        return luminanceTotal / sampleCount > 0.55
    }

    private func menuBarOverlayFrame(for separatorFrame: CGRect, covering itemFrames: [CGRect], on screen: NSScreen) -> CGRect {
        let menuBarHeight = screen.menuBarHeight
        let minX = max(screen.frame.minX, itemFrames.reduce(separatorFrame.minX) { min($0, $1.minX) })
        let maxX = min(screen.frame.maxX, itemFrames.reduce(separatorFrame.maxX) { max($0, $1.maxX) })
        return CGRect(
            x: minX,
            y: screen.frame.maxY - menuBarHeight,
            width: max(20, maxX - minX),
            height: menuBarHeight
        )
    }

    private func menuBarWindowList() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    }

    private func visibleMenuBarItemQuartzRect(from info: [String: Any], on screen: NSScreen) -> CGRect? {
        let currentProcessID = ProcessInfo.processInfo.processIdentifier
        let screenQuartzRect = quartzRectFromAppKitRect(screen.frame)
        let menuBarHeight = screen.menuBarHeight
        let maxMenuBarQuartzY = screenQuartzRect.minY + menuBarHeight + 6
        let appBundleIdentifier = Bundle.main.bundleIdentifier
        guard (info[kCGWindowOwnerPID as String] as? Int32) != currentProcessID,
              !isHiddenBarStatusWindow(info, appBundleIdentifier: appBundleIdentifier),
              let layer = info[kCGWindowLayer as String] as? Int,
              layer == 25,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let quartzRect = rectFromWindowBounds(bounds),
              quartzRect.intersects(screenQuartzRect),
              quartzRect.minY >= screenQuartzRect.minY - 1,
              quartzRect.minY <= maxMenuBarQuartzY,
              quartzRect.height > 4,
              quartzRect.width > 4
        else { return nil }
        return quartzRect
    }

    private func preferredCaptureScreens() -> [NSScreen] {
        let preferred = btnExpandCollapse.button?.window?.screen ?? activeStatusItemScreen ?? NSScreen.main
        guard let first = preferred else { return NSScreen.screens }
        return [first] + NSScreen.screens.filter { $0 !== first }
    }

    private func currentExpandCollapseGeometry() -> (frame: CGRect, screen: NSScreen)? {
        if let frame = btnExpandCollapse.button?.window?.frame,
           let screen = btnExpandCollapse.button?.window?.screen {
            return (frame, screen)
        }
        guard let frame = activeExpandCollapseFrame else { return nil }
        let screen = activeStatusItemScreen
            ?? NSScreen.screens.first { $0.frame.intersects(frame) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let resolvedScreen = screen else { return nil }
        return (frame, resolvedScreen)
    }

    private func statusItemQuartzRect(named name: String, statusItem: NSStatusItem, from windowList: [[String: Any]], on screen: NSScreen) -> CGRect? {
        let screenQuartzRect = quartzRectFromAppKitRect(screen.frame)
        let menuBarQuartzRect = quartzMenuBarRect(on: screen)
        let appBundleIdentifier = Bundle.main.bundleIdentifier
        let namedWindows = windowList.compactMap { info -> CGRect? in
            guard (info[kCGWindowName as String] as? String) == name,
                  let quartzRect = statusItemWindowQuartzRect(from: info, screenQuartzRect: screenQuartzRect, menuBarQuartzRect: menuBarQuartzRect)
            else { return nil }
            return quartzRect
        }
        if let namedWindow = namedWindows.sorted(by: { $0.minX < $1.minX }).first {
            return namedWindow
        }
        guard let expectedFrame = statusItem.button?.window?.frame else { return nil }
        let expectedQuartzRect = quartzRectFromAppKitRect(expectedFrame)
        let bundleWindows = windowList.compactMap { info -> CGRect? in
            guard let title = info[kCGWindowName as String] as? String,
                  title == appBundleIdentifier || title.hasPrefix("hiddenbar_"),
                  let quartzRect = statusItemWindowQuartzRect(from: info, screenQuartzRect: screenQuartzRect, menuBarQuartzRect: menuBarQuartzRect)
            else { return nil }
            return quartzRect
        }
        return bundleWindows.sorted {
            statusItemMatchScore($0, expectedQuartzRect: expectedQuartzRect) < statusItemMatchScore($1, expectedQuartzRect: expectedQuartzRect)
        }.first
    }

    private func statusItemWindowQuartzRect(from info: [String: Any], screenQuartzRect: CGRect, menuBarQuartzRect: CGRect) -> CGRect? {
        guard let layer = info[kCGWindowLayer as String] as? Int,
              layer == 25,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let quartzRect = rectFromWindowBounds(bounds),
              quartzRect.intersects(screenQuartzRect),
              quartzRect.intersects(menuBarQuartzRect)
        else { return nil }
        return quartzRect
    }

    private func statusItemMatchScore(_ quartzRect: CGRect, expectedQuartzRect: CGRect) -> CGFloat {
        abs(quartzRect.midX - expectedQuartzRect.midX)
            + abs(quartzRect.midY - expectedQuartzRect.midY)
            + abs(quartzRect.width - expectedQuartzRect.width)
            + abs(quartzRect.height - expectedQuartzRect.height)
    }

    private func quartzMenuBarRect(on screen: NSScreen) -> CGRect {
        let screenQuartzRect = quartzRectFromAppKitRect(screen.frame)
        let menuBarHeight = screen.menuBarHeight
        return CGRect(
            x: screenQuartzRect.minX,
            y: screenQuartzRect.minY - 2,
            width: screen.frame.width,
            height: menuBarHeight + 4
        )
    }

    // Tuckaway's arrow, separators and spacers, which aren't icons to show in the row.
    func isHiddenBarStatusWindow(_ info: [String: Any], appBundleIdentifier: String?) -> Bool {
        guard let title = info[kCGWindowName as String] as? String else { return false }
        return title == appBundleIdentifier || title.hasPrefix("hiddenbar_") || title.hasPrefix("tuckaway_spacer_")
    }

    private func rectFromWindowBounds(_ bounds: [String: Any]) -> CGRect? {
        guard let x = bounds["X"] as? NSNumber,
              let y = bounds["Y"] as? NSNumber,
              let width = bounds["Width"] as? NSNumber,
              let height = bounds["Height"] as? NSNumber
        else { return nil }
        return CGRect(
            x: CGFloat(truncating: x),
            y: CGFloat(truncating: y),
            width: CGFloat(truncating: width),
            height: CGFloat(truncating: height)
        )
    }

    // Quartz measures y down from the top of the primary screen (the one with
    // the origin), not from NSScreen.main, which is whichever has key focus.
    // MenuBarCoordinateSpace does the arithmetic, so it is covered by tests.
    private static func coordinateSpace(fallbackMaxY: CGFloat) -> MenuBarCoordinateSpace.Conversion {
        .init(primaryScreenMaxY: NSScreen.screens.first?.frame.maxY, fallbackMaxY: fallbackMaxY)
    }

    private func appKitRectFromQuartzRect(_ quartzRect: CGRect, on screen: NSScreen) -> CGRect {
        MenuBarCoordinateSpace.appKitRect(fromQuartz: quartzRect,
                                          in: Self.coordinateSpace(fallbackMaxY: screen.frame.maxY))
    }

    private func quartzRectFromAppKitRect(_ appKitRect: CGRect) -> CGRect {
        MenuBarCoordinateSpace.quartzRect(fromAppKit: appKitRect,
                                          in: Self.coordinateSpace(fallbackMaxY: appKitRect.maxY))
    }

    func activateHiddenItem(atSourceX sourceX: CGFloat, from capture: HiddenItemsBarCapture) {
        guard canForwardClicksToMenuBarItems() else { return openBarForMissingAccessibility() }
        hiddenItemsBarController.hide()
        hiddenItemsSeparatorOverlayController.hide()
        menuBarEngine.expand()
        showArrow(opensBar: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self = self else { return }
            let clickPoint = CGPoint(
                x: sourceX,
                y: capture.items.first(where: { $0.sourceRect.minX <= sourceX && sourceX <= $0.sourceRect.maxX })?.sourceRect.midY ?? capture.screen.frame.maxY - 12
            )
            self.postClick(at: clickPoint)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.collapseMenuBar()
            }
        }
    }

    private func postClick(at appKitPoint: CGPoint) {
        let space = Self.coordinateSpace(fallbackMaxY: appKitPoint.y)
        environment.click(MenuBarCoordinateSpace.quartzPoint(fromAppKit: appKitPoint, in: space))
    }

    private func canForwardClicksToMenuBarItems() -> Bool {
        environment.canClickIcons()
    }

    // The separator engine hides without Accessibility, so its row can be open
    // without it. The user can click the icon in the open bar meanwhile.
    private func openBarForMissingAccessibility() {
        expandMenubar(force: true)
        guard !didAskForAccessibility else { return }
        didAskForAccessibility = true
        environment.requestAccessibility()
    }
}

//MARK: - Separate hidden items bar on macOS 27
extension StatusBarController {
    private var hiddenSectionPeeker: HiddenSectionPeeking? {
        menuBarEngine as? HiddenSectionPeeking
    }

    private enum NativeSeparateBarTiming {
        // How long macOS takes to lay out the bar after the restriction changes.
        static let reflowDelay: TimeInterval = 0.2
        // How long a click waits for the app to open a menu before the icon is
        // hidden again, and how often it checks whether that menu is still open.
        static let menuOpenGrace: TimeInterval = 1.5
        static let menuPollInterval: TimeInterval = 0.25
        static let menuLongOpen: TimeInterval = 10
    }

    // The menu of an icon picked before no longer counts.
    private func startHiddenItemsRequest() -> Int {
        nativeMenuWatchTimer?.invalidate()
        nativeMenuWatchTimer = nil
        hiddenItemsRequest += 1
        return hiddenItemsRequest
    }

    private func endHiddenItemsRequest() {
        _ = startHiddenItemsRequest()
        isOpeningSeparateBar = false
        hiddenItemsFreezeController.hide()
        hiddenSectionPeeker?.endPeek()
    }

    // Prefers the arrow's display when it holds hidden items, otherwise picks
    // the display with the most hidden items (first on ties) so multi-display
    // Accessibility coordinates don't drop the separate bar.
    static func selectSeparateBarDisplay(
        items: [MenuBarInventoryItem],
        preferredDisplay: MenuBarDisplay,
        displays: [MenuBarDisplay]
    ) -> (display: MenuBarDisplay, items: [MenuBarInventoryItem])? {
        func itemsOn(_ display: MenuBarDisplay) -> [MenuBarInventoryItem] {
            items
                .filter { display.accessibilityFrame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
                .sorted { $0.frame.minX < $1.frame.minX }
        }
        let preferredItems = itemsOn(preferredDisplay)
        if !preferredItems.isEmpty {
            return (preferredDisplay, preferredItems)
        }
        var best: (display: MenuBarDisplay, items: [MenuBarInventoryItem])?
        for candidate in displays where candidate.identifier != preferredDisplay.identifier {
            let candidateItems = itemsOn(candidate)
            guard !candidateItems.isEmpty else { continue }
            if best == nil || candidateItems.count > best!.items.count {
                best = (candidate, candidateItems)
            }
        }
        return best
    }

    // macOS 27 draws status items into the menu bar, so the hidden icons are
    // captured from the bar itself: a still image of the bar covers them, the
    // hidden section shows behind it for a moment, and the capture leaves out
    // Tuckaway's windows. Anything missing falls back to expanding.
    private func showNativeHiddenItemsBar() {
        guard #available(macOS 14.0, *),
              let peeker = hiddenSectionPeeker,
              canCaptureScreenForSeparatePanel(),
              let arrowFrame = environment.arrowFrame(btnExpandCollapse)
        else { return expandMenubar() }
        let displays = MenuBarDisplayInventory.current()
        guard let preferredDisplay = displays.first(where: { $0.appKitFrame.contains(CGPoint(x: arrowFrame.midX, y: arrowFrame.midY)) }),
              let initialSelection = Self.selectSeparateBarDisplay(items: peeker.hiddenItems, preferredDisplay: preferredDisplay, displays: displays),
              let initialScreen = NSScreen.screens.first(where: { $0.frame == initialSelection.display.appKitFrame })
        else { return expandMenubar() }
        let display = initialSelection.display
        let menuBarHeight = initialScreen.menuBarHeight
        let frames = initialSelection.items.map(\.frame)
        guard let strip = MenuBarStripGeometry.strip(covering: frames, menuBarHeight: menuBarHeight, on: display) else {
            return expandMenubar()
        }

        timer?.invalidate()
        let request = startHiddenItemsRequest()
        isOpeningSeparateBar = true
        // The whole capture takes well under a second. If an answer never comes,
        // don't leave a picture over the live bar, or the row opening for good.
        environment.after(3, DispatchWorkItem { [weak self] in
            guard let self, request == self.hiddenItemsRequest, self.isOpeningSeparateBar else { return }
            NSLog("SeparateBar: capture didn't finish; giving up")
            self.endHiddenItemsRequest()
        })
        let stripFrame = display.appKitRect(fromAccessibility: strip)
        environment.captureStrip(strip, display, false) { [weak self] still, _ in
            guard let self, request == self.hiddenItemsRequest else { return }
            if let still {
                self.hiddenItemsFreezeController.show(still, frame: stripFrame)
            }
            peeker.peekHiddenSection { [weak self] succeeded in
                guard let self, request == self.hiddenItemsRequest else { return }
                guard succeeded else {
                    return self.openBarInstead()
                }
                self.environment.after(NativeSeparateBarTiming.reflowDelay, DispatchWorkItem { [weak self] in
                    guard let self, request == self.hiddenItemsRequest else { return }
                    // Where the icons are now, not where the last full read saw them.
                    peeker.refreshHiddenItemFrames(listed: []) { [weak self] fresh in
                        guard let self, request == self.hiddenItemsRequest else { return }
                        let freshDisplays = MenuBarDisplayInventory.current()
                        // Without any icon left there's nothing to take a picture of.
                        guard let freshSelection = Self.selectSeparateBarDisplay(items: fresh, preferredDisplay: display, displays: freshDisplays) else {
                            return self.openBarInstead()
                        }
                        let captureDisplay = freshSelection.display
                        guard let captureScreen = NSScreen.screens.first(where: { $0.frame == captureDisplay.appKitFrame }) else {
                            return self.openBarInstead()
                        }
                        let hiddenItems = freshSelection.items
                        let captureMenuBarHeight = captureScreen.menuBarHeight
                        let fallbackStrip = captureDisplay == display ? strip : nil
                        guard let freshStrip = MenuBarStripGeometry.strip(covering: hiddenItems.map(\.frame),
                                                                          menuBarHeight: captureMenuBarHeight,
                                                                          on: captureDisplay) ?? fallbackStrip else {
                            return self.openBarInstead()
                        }
                        environment.captureStrip(freshStrip, captureDisplay, true) { [weak self] image, scale in
                            guard let self, request == self.hiddenItemsRequest else { return }
                            peeker.endPeek()
                            self.environment.after(NativeSeparateBarTiming.reflowDelay, DispatchWorkItem { [weak self] in
                                guard let self, request == self.hiddenItemsRequest else { return }
                                self.hiddenItemsFreezeController.hide()
                                guard let image,
                                      let capture = self.nativeHiddenItemsCapture(from: image, scale: scale, strip: freshStrip,
                                                                                  items: hiddenItems, display: captureDisplay, screen: captureScreen)
                                else {
                                    return self.openBarInstead()
                                }
                                self.isOpeningSeparateBar = false
                                self.hiddenItemsBarController.show(capture: capture, menuProvider: { [weak self] in
                                    self?.hiddenItemMenu(for: $0)
                                }) { [weak self] sourceX in
                                    guard let item = capture.items.first(where: { $0.sourceRect.minX <= sourceX && sourceX <= $0.sourceRect.maxX }) else { return }
                                    self?.clickNativeHiddenItem(at: captureDisplay.accessibilityRect(fromAppKit: item.sourceRect), listed: fresh)
                                }
                                self.announceSeparateBar()
                                self.showArrow(opensBar: false)
                                self.autoCollapseIfNeeded()
                            })
                        }
                    }
                })
            }
        }
    }

    // The separate bar or a hidden icon couldn't be shown.
    // The engine may have opened the bar already. It would hide again once things
    // settle, which expanding takes back, so start the time it stays open here.
    private func openBarInstead() {
        endHiddenItemsRequest()
        expandMenubar()
        autoCollapseIfNeeded()
    }

    private func nativeHiddenItemsCapture(from image: CGImage, scale: CGFloat, strip: CGRect, items hiddenItems: [MenuBarInventoryItem],
                                          display: MenuBarDisplay, screen: NSScreen) -> HiddenItemsBarCapture? {
        let items = hiddenItems.enumerated().compactMap { index, hidden -> HiddenItemsBarItem? in
            guard let pixels = MenuBarStripGeometry.pixelRect(of: hidden.frame, in: strip, scale: scale),
                  let cropped = image.cropping(to: pixels) else { return nil }
            let sourceRect = display.appKitRect(fromAccessibility: hidden.frame)
            let appName = hidden.bundleIdentifier.flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName
            }
            let name = MenuBarItemNaming.displayName(appName: appName, title: hidden.title,
                                                     isSystemExtra: hidden.bundleIdentifier == MenuBarItemNaming.systemExtraOwner)
            return HiddenItemsBarItem(image: NSImage(cgImage: cropped, size: sourceRect.size),
                                      sourceRect: sourceRect, windowNumber: index,
                                      name: name, bundleIdentifier: hidden.bundleIdentifier)
        }
        guard !items.isEmpty, let first = hiddenItems.first?.frame else { return nil }
        // The bar at the first icon's left edge, at the icons' height: icons
        // leave their outermost column empty.
        let sliver = CGRect(x: first.minX, y: first.minY, width: 1 / scale, height: first.height)
        let background = MenuBarStripGeometry.pixelRect(of: sliver, in: strip, scale: scale)
            .flatMap { image.cropping(to: $0) }
        let color = NSBitmapImageRep(cgImage: image).colorAt(x: 0, y: image.height / 2)?.usingColorSpace(.sRGB)
        let luminance = color.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent } ?? 1
        return HiddenItemsBarCapture(items: items, screen: screen, separatorFrame: .zero, menuBarOverlayFrame: .zero,
                                     prefersDarkBackground: luminance < 0.5,
                                     backgroundImage: background.map { NSImage(cgImage: $0, size: CGSize(width: 1, height: first.height)) })
    }

    // Shows the hidden section again, clicks the real icon, and hides it once
    // the menu or popover that click opened has closed.
    // `listed` is what the frame was picked from; the bar may have been read since.
    private func clickNativeHiddenItem(at frame: CGRect, listed: [MenuBarInventoryItem]) {
        guard let peeker = hiddenSectionPeeker else { return }
        guard canForwardClicksToMenuBarItems() else { return openBarForMissingAccessibility() }
        hiddenItemsBarController.hide()
        updateExpandIcon()
        timer?.invalidate()
        let request = startHiddenItemsRequest()
        // Of a row still being made, which won't take it away any more.
        hiddenItemsFreezeController.hide()
        let owner = ownerPID(ofMenuBarItemAt: frame, among: listed)
        peeker.peekHiddenSection { [weak self] succeeded in
            guard let self, request == self.hiddenItemsRequest else { return }
            guard succeeded else { return self.openBarInstead() }
            self.environment.after(NativeSeparateBarTiming.reflowDelay, DispatchWorkItem { [weak self] in
                guard let self, request == self.hiddenItemsRequest else { return }
                // The icon may have shifted since the row was captured; click
                // where it is now.
                peeker.refreshHiddenItemFrames(listed: listed) { [weak self] fresh in
                    guard let self, request == self.hiddenItemsRequest else { return }
                    guard let target = MenuBarStripGeometry.currentFrame(ofItemAt: frame, in: listed, among: fresh) else {
                        // Its app quit, took the icon away, or is too busy to say where it is.
                        self.environment.beep()
                        return peeker.endPeek()
                    }
                    let windowsBefore = owner.map { Set(self.onScreenWindows(ownedBy: $0).keys) } ?? []
                    self.environment.click(CGPoint(x: target.midX, y: target.midY))
                    self.endPeekWhenMenuCloses(owner: owner, icon: target, ignoring: windowsBefore, request: request)
                }
            })
        }
    }

    private func ownerPID(ofMenuBarItemAt frame: CGRect, among items: [MenuBarInventoryItem]) -> pid_t? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let bundle = items.first(where: { $0.frame.contains(center) })?.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier
    }

    // By window number.
    private func onScreenWindows(ownedBy pid: pid_t) -> [Int: (layer: Int?, frame: CGRect?)] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.reduce(into: [:]) { result, info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid, let number = info[kCGWindowNumber as String] as? Int else { return }
            let bounds = info[kCGWindowBounds as String] as? NSDictionary
            result[number] = (info[kCGWindowLayer as String] as? Int, bounds.flatMap { CGRect(dictionaryRepresentation: $0) })
        }
    }

    // Some apps keep a window on screen all the time, so only windows that
    // appeared after the click count as its menu. An ordinary window doesn't
    // need its icon in the bar.
    private func endPeekWhenMenuCloses(owner: pid_t?, icon: CGRect, ignoring windowsBefore: Set<Int>, request: Int) {
        let start = environment.uptime()
        var sawMenu = false
        var lastCheck = start
        nativeMenuWatchTimer?.invalidate()
        let timer = Timer.scheduledAlsoDuringAlerts(withTimeInterval: NativeSeparateBarTiming.menuPollInterval, repeats: true) { [weak self] timer in
            guard let self, request == self.hiddenItemsRequest else { return timer.invalidate() }
            // A window left open (a player, say) doesn't need as close a watch
            // as a menu, and listing every window isn't free.
            let isLongOpen = self.environment.uptime() - start > NativeSeparateBarTiming.menuLongOpen
            guard !isLongOpen || self.environment.uptime() - lastCheck >= 1 else { return }
            lastCheck = self.environment.uptime()
            let isMenuOpen = owner.map {
                self.onScreenWindows(ownedBy: $0).contains { number, window in
                    !windowsBefore.contains(number) && MenuBarIconWindow.isOpened(from: icon, layer: window.layer, frame: window.frame)
                }
            } ?? false
            sawMenu = sawMenu || isMenuOpen
            let waitedForMenu = self.environment.uptime() - start > NativeSeparateBarTiming.menuOpenGrace
            guard !isMenuOpen && (sawMenu || waitedForMenu) else { return }
            timer.invalidate()
            self.nativeMenuWatchTimer = nil
            self.hiddenSectionPeeker?.endPeek()
        }
        timer.tolerance = NativeSeparateBarTiming.menuPollInterval / 5
        nativeMenuWatchTimer = timer
    }
}

//MARK: - Find Hidden Icon (macOS 27)
extension StatusBarController {
    // Opening an icon relies on showing the hidden section for a moment.
    static var supportsHiddenIconSearch: Bool {
        MenuBarEngineFactory.usesNativeVisibility
    }

    @objc func showHiddenIconSearch() {
        guard Self.supportsHiddenIconSearch else { return }
        // Every icon is hidden on purpose then; the arrow ends it.
        guard !isPresenting else { return environment.beep() }
        guard let peeker = hiddenSectionPeeker,
              let arrowFrame = btnExpandCollapse.button?.window?.frame,
              let screen = btnExpandCollapse.button?.window?.screen else { return }
        if hiddenIconSearch.isVisible { return hiddenIconSearch.hide() }
        // Close the separate bar properly, including a capture still in flight.
        endHiddenItemsRequest()
        let listed = peeker.hiddenItems
        let entries = listed.sorted { $0.frame.minX < $1.frame.minX }.map { item -> HiddenIconSearchController.Entry in
            let app = item.bundleIdentifier.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
            let name = MenuBarItemNaming.displayName(appName: app?.localizedName, title: item.title,
                                                     isSystemExtra: item.bundleIdentifier == MenuBarItemNaming.systemExtraOwner)
            return HiddenIconSearchController.Entry(name: name ?? item.bundleIdentifier ?? "", icon: app?.icon, frame: item.frame)
        }
        hiddenItemsBarController.hide()
        updateExpandIcon()
        hiddenIconSearch.show(entries: entries, below: arrowFrame, on: screen) { [weak self] entry in
            self?.openHiddenIcon(at: entry.frame, listed: listed)
        }
    }

    // Collapsed, the icon is shown for the click and hidden again once its menu
    // closes; expanded, it is already there.
    func openHiddenIcon(at frame: CGRect, listed: [MenuBarInventoryItem]) {
        guard !isPresenting else { return }
        if isCollapsed {
            clickNativeHiddenItem(at: frame, listed: listed)
        } else if canForwardClicksToMenuBarItems(), let peeker = hiddenSectionPeeker {
            // The list may be older than the bar: an icon moved, or changed width.
            peeker.refreshHiddenItemFrames(listed: listed) { [weak self] fresh in
                guard let self, !self.isCollapsed, !self.isPresenting else { return }
                guard let target = MenuBarStripGeometry.currentFrame(ofItemAt: frame, in: listed, among: fresh) else {
                    return self.environment.beep()
                }
                self.environment.click(CGPoint(x: target.midX, y: target.midY))
            }
        }
    }
}

//MARK: - Profiles (macOS 27)
extension StatusBarController {
    static func describe(_ reason: MenuBarProfiles.SwitchReason) -> String {
        switch reason {
        case .place(let label):
            return label.map { String(format: "Switched at %@".localized, $0) } ?? "Switched at this place".localized
        case .app(let bundle):
            return String(format: "Switched while %@ is open".localized, GeneralSettingsModel.appName(bundle))
        case .schedule:
            return "Switched by its schedule".localized
        case .display:
            return "Switched for the connected display".localized
        }
    }

    fileprivate func profilesMenuItem() -> NSMenuItem {
        let profiles = profilesStore.profiles
        let submenu = NSMenu()
        let arrow = NSMenuItem(title: "Use the Arrow".localized, action: #selector(selectProfile(_:)), keyEquivalent: "")
        arrow.target = self
        arrow.state = profiles.active == nil ? .on : .off
        submenu.addItem(arrow)
        for name in profiles.names {
            let item = NSMenuItem(title: name, action: #selector(selectProfile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = profiles.active == name ? .on : .off
            if #available(macOS 14.4, *), let reason = profiles.switchReason(for: name) {
                item.subtitle = Self.describe(reason)
            }
            submenu.addItem(item)
        }
        submenu.addItem(NSMenuItem.separator())
        let save = NSMenuItem(title: "Save Current Layout as Profile…".localized, action: #selector(saveProfile), keyEquivalent: "")
        save.target = self
        submenu.addItem(save)
        if !profiles.names.isEmpty {
            let delete = NSMenuItem(title: "Delete Profile".localized, action: nil, keyEquivalent: "")
            let names = NSMenu()
            for name in profiles.names {
                let item = NSMenuItem(title: name, action: #selector(deleteProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = name
                names.addItem(item)
            }
            delete.submenu = names
            submenu.addItem(delete)

            let display = NSMenuItem(title: "When a Display Is Connected".localized, action: nil, keyEquivalent: "")
            let choices = NSMenu()
            for name in [nil] + profiles.names.map(Optional.some) {
                let item = NSMenuItem(title: name ?? "Don’t Switch".localized, action: #selector(setDisplayProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = name
                item.state = profiles.displayProfile == name ? .on : .off
                choices.addItem(item)
            }
            display.submenu = choices
            submenu.addItem(display)
        }
        let item = NSMenuItem(title: "Profiles".localized, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    // "When a Display Is Connected": switches to that profile while a second
    // display is attached, and back when it's unplugged.
    private func applyDisplayProfile() {
        guard menuBarEngine is ProfileApplying else { return }
        var profiles = profilesStore.profiles
        let before = profiles
        profiles.displaysChanged(external: !environment.externalDisplays().isEmpty)
        if profiles != before {
            applyProfiles(profiles)
        }
    }

    @objc private func setDisplayProfile(_ sender: NSMenuItem) {
        let next = sender.representedObject as? String
        var profiles = profilesStore.profiles
        guard profiles.displayProfile != next else { return }
        profiles.setDisplayProfile(next)
        applyProfiles(profiles)
        applyDisplayProfile()
    }

    // Runs the schedule check now and arms the per-minute timer, or stops it
    // when no profile has a schedule.
    func updateProfileSchedule() {
        guard menuBarEngine is ProfileApplying else { return }
        applyScheduledProfile()
        profileScheduleTimer?.invalidate()
        profileScheduleTimer = nil
        NotificationCenter.default.removeObserver(self, name: .NSSystemClockDidChange, object: nil)
        NotificationCenter.default.removeObserver(self, name: .NSSystemTimeZoneDidChange, object: nil)
        guard !profilesStore.profiles.schedules.isEmpty else { return }
        let now = Date()
        let nextMinute = Calendar.current.nextDate(after: now, matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(60)
        let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { [weak self] _ in
            self?.applyScheduledProfile()
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        profileScheduleTimer = timer
        NotificationCenter.default.addObserver(self, selector: #selector(handleClockChange), name: .NSSystemClockDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleClockChange), name: .NSSystemTimeZoneDidChange, object: nil)
    }

    // The timer drifts from the minute boundary after the clock jumps.
    @objc private func handleClockChange() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.updateProfileSchedule() }
            return
        }
        updateProfileSchedule()
    }

    private func applyScheduledProfile() {
        guard menuBarEngine is ProfileApplying else { return }
        var profiles = profilesStore.profiles
        guard !profiles.schedules.isEmpty || profiles.switched[.schedule] != nil else { return }
        let before = profiles
        let now = Self.time()
        profiles.timeChanged(minute: now.minute, day: now.day)
        if profiles != before {
            applyProfiles(profiles)
        }
    }

    // "While an App Is Open": the running apps decide, checked on every launch
    // and quit.
    @objc private func applyAppTriggeredProfile() {
        guard menuBarEngine is ProfileApplying else { return }
        var profiles = profilesStore.profiles
        guard !profiles.appTriggers.isEmpty || profiles.switched[.app] != nil else { return }
        let before = profiles
        profiles.appsChanged(running: runningAppBundles())
        if profiles != before {
            applyProfiles(profiles)
        }
    }

    private func runningAppBundles() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.compactMap(\.bundleIdentifier))
    }

    private static func time() -> (minute: Int, day: Int?) {
        let date = Date()
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return ((time.hour ?? 0) * 60 + (time.minute ?? 0), Calendar.current.ordinality(of: .day, in: .era, for: date))
    }

    private func triggerConditions() -> MenuBarProfiles.Conditions {
        let now = Self.time()
        return MenuBarProfiles.Conditions(running: runningAppBundles(),
                                          minute: now.minute,
                                          day: now.day,
                                          location: (lastLocation ?? profileLocation.lastKnown).map(MenuBarProfiles.Location.init))
    }

    // Returns whether that profile is still there, as setPlace does.
    @discardableResult
    func setAppTrigger(_ bundle: String?, forProfile name: String) -> Bool {
        var profiles = profilesStore.profiles
        guard profiles.profiles[name] != nil else { return false }
        profiles.setAppTrigger(bundle, for: name, now: triggerConditions())
        applyProfiles(profiles)
        applyAppTriggeredProfile()
        return true
    }

    // "At a Place": follows the Mac's location while any profile has a place.
    func updateProfilePlaces() {
        guard menuBarEngine is ProfileApplying else { return }
        let profiles = profilesStore.profiles
        profileLocation.onLocation = { [weak self] location in
            self?.applyPlaceProfile(location)
        }
        let needsLocation = !profiles.places.isEmpty || profiles.switched[.place] != nil
        // Without updates it would go stale.
        if !needsLocation { lastLocation = nil }
        profileLocation.setMonitoring(needsLocation)
    }

    private func applyPlaceProfile(_ location: CLLocation) {
        guard menuBarEngine is ProfileApplying else { return }
        lastLocation = location
        var profiles = profilesStore.profiles
        let before = profiles
        let place = MenuBarProfiles.Location(location)
        profiles.locationChanged(latitude: place.latitude, longitude: place.longitude, accuracy: place.accuracy)
        if profiles != before {
            applyProfiles(profiles)
        }
    }

    // Asks for Location access the first time, then reports where the Mac is
    // now, or nil if that isn't allowed or can't be found.
    func currentLocation(_ completion: @escaping (CLLocation?) -> Void) {
        profileLocation.currentLocation(completion)
    }

    var locationAccessDenied: Bool {
        [.denied, .restricted].contains(profileLocation.authorizationStatus)
    }

    // Places can come from an imported settings file, without anyone having asked.
    var isLocationUnasked: Bool { profileLocation.authorizationStatus == .notDetermined }

    // Returns whether that profile is still there.
    @discardableResult
    func setPlace(_ place: ProfilePlace?, forProfile name: String) -> Bool {
        var profiles = profilesStore.profiles
        guard profiles.profiles[name] != nil else { return false }
        profiles.setPlace(place, for: name, now: triggerConditions())
        applyProfiles(profiles)
        updateProfilePlaces()
        if place == nil {
            // Another profile may be used here too, and a Mac that stays put
            // reports no new location.
            if let lastLocation { applyPlaceProfile(lastLocation) }
        } else {
            profileLocation.currentLocation { [weak self] location in
                if let location { self?.applyPlaceProfile(location) }
            }
        }
        return true
    }

    @discardableResult
    func setSchedule(_ schedule: ProfileSchedule?, forProfile name: String) -> Bool {
        var profiles = profilesStore.profiles
        guard profiles.profiles[name] != nil else { return false }
        profiles.setSchedule(schedule, for: name, now: triggerConditions())
        applyProfiles(profiles)
        updateProfileSchedule()
        return true
    }

    var activeProfileName: String? {
        menuBarEngine is ProfileApplying ? profilesStore.profiles.active : nil
    }

    private func applyProfiles(_ profiles: MenuBarProfiles) {
        profilesStore.profiles = profiles
        (menuBarEngine as? ProfileApplying)?.setProfile(profiles.activeApps)
        NotificationCenter.default.post(name: .profileChanged, object: nil)
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        var profiles = profilesStore.profiles
        profiles.active = sender.representedObject as? String
        applyProfiles(profiles)
    }

    // Saves what the collapsed bar shows now under a name, and switches to it.
    @objc func saveProfile() {
        guard let engine = menuBarEngine as? ProfileApplying else { return }
        engine.readVisibleApps { [weak self] apps in
            // Nothing read yet, or nothing visible: a profile that hides every
            // icon isn't what saving the current layout means.
            guard let apps else { return GeneralSettingsModel.explainUnreadableLayout() }
            RunLoop.afterMainQueue { self?.nameProfile(keeping: apps) }
        }
    }

    func nameProfile(keeping apps: [String]) {
        // Replacing one is what Use Current Layout is for.
        guard let name = GeneralSettingsModel.askForProfileName("Name this profile".localized,
                                                                detail: "It keeps the apps that are visible right now.".localized,
                                                                button: "Save".localized,
                                                                isTaken: { self.profilesStore.profiles.profiles[$0] != nil })
        else { return }
        addProfile(name, keeping: apps)
    }

    func addProfile(_ name: String, keeping apps: [String]) {
        var profiles = profilesStore.profiles
        profiles.save(name, apps: apps)
        profiles.active = name
        applyProfiles(profiles)
        // What was answered is in this layout, so undoing it changes this one.
        newAppAnswer?.profile = name
    }

    @objc private func deleteProfile(_ sender: NSMenuItem) {
        // It takes the schedule, place and shortcut with it, and is one slip away
        // from the profile next to it.
        guard let name = sender.representedObject as? String, GeneralSettingsModel.confirmDeletingProfile(name) else { return }
        deleteProfile(named: name)
    }

    func deleteProfile(named name: String) {
        var profiles = profilesStore.profiles
        let wasActive = profiles.active == name
        profiles.delete(name, now: triggerConditions())
        applyProfiles(profiles)
        updateProfileSchedule()
        updateProfilePlaces()
        // A later profile with the same name shouldn't inherit the shortcut.
        var shortcuts = Preferences.profileShortcuts
        if shortcuts.removeValue(forKey: name) != nil {
            Preferences.profileShortcuts = shortcuts
            (NSApp.delegate as? AppDelegate)?.registerProfileHotKeys()
        }
        // An open app may also trigger another profile. Not over one the user
        // picked.
        guard wasActive else { return }
        applyDisplayProfile()
        applyAppTriggeredProfile()
        // A Mac that stays put reports no new location.
        if let lastLocation { applyPlaceProfile(lastLocation) }
    }

    // From Settings. The shortcut moves with the name.
    func renameProfile(_ name: String, to newName: String) -> Bool {
        var profiles = profilesStore.profiles
        guard profiles.rename(name, to: newName, now: triggerConditions()) else { return false }
        applyProfiles(profiles)
        if newAppAnswer?.profile == name { newAppAnswer?.profile = newName }
        var shortcuts = Preferences.profileShortcuts
        if name != newName, let shortcut = shortcuts.removeValue(forKey: name) {
            shortcuts[newName] = shortcut
            Preferences.profileShortcuts = shortcuts
            (NSApp.delegate as? AppDelegate)?.registerProfileHotKeys()
        }
        return true
    }

    // Replaces the profile's apps with what the collapsed bar shows now, the
    // way saving it did. Calls back with false when nothing could be read.
    func updateProfileToCurrentLayout(_ name: String, completion: @escaping (Bool) -> Void) {
        guard let engine = menuBarEngine as? ProfileApplying else { return completion(false) }
        engine.readVisibleApps { [weak self] apps in
            guard let self, let apps else { return completion(false) }
            var profiles = self.profilesStore.profiles
            // Deleted meanwhile, from the arrow's menu.
            guard profiles.profiles[name] != nil else { return completion(false) }
            profiles.setApps(apps, for: name)
            self.applyProfiles(profiles)
            if profiles.active == name { self.newAppAnswer?.profile = name }
            completion(true)
        }
    }

    func removeApp(_ bundle: String, fromProfile name: String) {
        var profiles = profilesStore.profiles
        guard let apps = profiles.profiles[name] else { return }
        profiles.setApps(apps.filter { $0 != bundle }, for: name)
        applyProfiles(profiles)
    }

    // From its shortcut, which nothing on screen may answer.
    func toggleProfileFromShortcut(named name: String) {
        let before = activeProfileName
        toggleProfile(named: name)
        guard activeProfileName != before else { return }
        VoiceOver.announce(String(format: "Profile: %@".localized, activeProfileName ?? "Use the Arrow".localized))
    }

    func toggleProfile(named name: String) {
        guard menuBarEngine is ProfileApplying else { return }
        var profiles = profilesStore.profiles
        let before = profiles
        profiles.toggle(name)
        if profiles != before {
            applyProfiles(profiles)
        }
    }
}

//MARK: - Presentation mode (macOS 27)
extension StatusBarController {
    // Only the native engine can hide icons on the visible side.
    static var supportsPresentationMode: Bool {
        MenuBarEngineFactory.usesNativeVisibility
    }

    var isPresenting: Bool {
        (menuBarEngine as? PresentationModeProviding)?.isPresenting ?? false
    }

    // From its shortcut, which nothing on screen may answer.
    func togglePresentationModeFromShortcut() {
        let wasPresenting = isPresenting
        togglePresentationMode()
        guard isPresenting != wasPresenting else { return }
        VoiceOver.announce(isPresenting ? "Presentation mode is on".localized : "Presentation mode is off".localized)
    }

    // Hides every app's icon but the arrow, for screen sharing or recording.
    @objc func togglePresentationMode() {
        guard let presenter = menuBarEngine as? PresentationModeProviding else { return }
        let presenting = !presenter.isPresenting
        // Menu Bar Items needs the icons. It may be behind other windows, and the
        // user about to share the screen, so don't refuse in silence.
        guard !(presenting && isManagingItems) else { return environment.beep() }
        let wasCollapsed = isCollapsed
        if presenting {
            isExpandedForCommand = false
            isSuspendedForCommand = false
            timer?.invalidate()
            endHiddenItemsRequest()
            hiddenItemsBarController.hide()
            // It had the arrow that hides, which would be back after the mode.
            updateExpandIcon()
            hiddenIconSearch.hide()
            newAppPrompt.hide()
        }
        presenter.setPresenting(presenting)
        updateActivityReveal()
        // The engine opens the bar if an app launch or a wake made it forget the
        // layout meanwhile. The user had it hidden, so hide it again, but not
        // before that app's icon can be read.
        if !presenting && wasCollapsed && !isCollapsed { collapseSupervisor.collapseSoon() }
        NSLog("PresentationMode: \(presenting ? "on" : "off")")
        if !presenting {
            if isCollapsed { revealUpdatedApps() } else { hideAlwaysHiddenSectionSoon() }
            showNextNewAppPrompt()
            autoCollapseIfNeeded()
        }
    }
}

//MARK: - Separate hidden items bar: hover and menus
extension StatusBarController {
    private func showHiddenItemsBar() {
        // It would lie under the row, and keep the keyboard.
        hiddenIconSearch.hide()
        if hiddenSectionPeeker != nil {
            showNativeHiddenItemsBar()
        } else {
            expandHiddenItemsBar()
        }
    }

    // Not when the pointer only passed over the menu bar.
    private func announceSeparateBar() {
        guard hoverRowLeaveTimer?.isValid != true else { return }
        VoiceOver.announce("Hidden icons".localized)
    }

    // With "Hover to expand" on, hovering opens the row instead of the bar,
    // and the row closes once the pointer has left both it and the menu bar.
    private func openHiddenItemsBarOnHover() {
        guard !isSeparateBarInUse, !hiddenIconSearch.isVisible, !hiddenItemsFreezeController.isVisible else { return }
        showHiddenItemsBar()
        hoverRowLeaveTimer?.invalidate()
        var watch = HoverRowWatch(start: Date())
        hoverRowLeaveTimer = Timer.scheduledAlsoDuringAlerts(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let isInside = self.isMouseInMenuBar || self.isMouseInSeparateBar
            switch watch.step(at: Date(), isRowVisible: self.isSeparateHiddenItemsBarVisible,
                              isOpening: self.isOpeningSeparateBar || self.hiddenItemsFreezeController.isVisible || self.hiddenSectionPeeker?.isPeeking == true,
                              isInside: isInside) {
            case .keepWatching: break
            case .stop: timer.invalidate()
            case .close:
                timer.invalidate()
                self.collapseMenuBar()
            }
        }
    }

    // Right-click on an icon in the row. On macOS 27 an app can be kept
    // visible from here, the same mark the new-app question sets.
    private func hiddenItemMenu(for item: HiddenItemsBarItem) -> NSMenu? {
        let menu = NSMenu()
        if let bundle = item.bundleIdentifier, newAppReporter != nil {
            let keep = NSMenuItem(title: "Keep Visible".localized, action: #selector(keepHiddenItemVisible(_:)), keyEquivalent: "")
            keep.target = self
            keep.representedObject = bundle
            menu.addItem(keep)
            menu.addItem(NSMenuItem.separator())
        }
        let manage = NSMenuItem(title: "Manage Menu Bar Items…".localized, action: #selector(openMenuBarItemManager), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        return menu
    }

    @objc private func keepHiddenItemVisible(_ sender: NSMenuItem) {
        guard let bundle = sender.representedObject as? String else { return }
        collapseMenuBar()
        keepVisible(bundle)
    }
}

//MARK: - New menu bar apps (macOS 27)
extension StatusBarController {
    private var newAppReporter: NewMenuBarAppReporting? {
        menuBarEngine as? NewMenuBarAppReporting
    }

    private func setupNewAppPrompts() {
        newAppReporter?.onNewApps = { [weak self] bundles in
            guard let self else { return }
            self.newAppQueue.add(bundles)
            self.showNextNewAppPrompt()
        }
    }

    // Called when the running apps change: NSWorkspace doesn't announce that an
    // app living only in the menu bar quit (see observeRunningApplications).
    private func dropQuestionsAboutQuitApps() {
        let quit = newAppQueue.dropQuit(isRunning: Self.isRunning)
        guard !quit.isEmpty else { return }
        if let asked = newAppPrompt.bundleIdentifier, quit.contains(asked) {
            newAppPrompt.hide()
        }
        showNextNewAppPrompt()
    }

    private static func isRunning(_ bundle: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
    }

    private func showNextNewAppPrompt() {
        _ = newAppQueue.dropQuit(isRunning: Self.isRunning)
        guard !newAppPrompt.isVisible, !isPresenting, let bundle = newAppQueue.next,
              let arrowFrame = btnExpandCollapse.button?.window?.frame,
              let screen = btnExpandCollapse.button?.window?.screen
        else { return }
        newAppPrompt.show(bundleIdentifier: bundle, below: arrowFrame, on: screen) { [weak self] keep in
            guard let self else { return }
            self.newAppQueue.remove(bundle)
            if keep {
                self.keepVisible(bundle)
            } else {
                self.newAppReporter?.resolveNewApp(bundle, keepVisible: false)
                self.remove(bundle, fromProfile: self.profilesStore.profiles.active)
            }
            // After answering, since keepVisible drops an undo for the same app.
            self.newAppAnswer = NewAppAnswerUndo(bundle: bundle, wasKeptVisible: keep, answeredAt: Date(),
                                                  profile: self.profilesStore.profiles.active)
            self.showNextNewAppPrompt()
        }
    }

    // The undo to offer right now: still fresh, and the app still running, since
    // a decision about an app that quit can't be shown to make a difference.
    private var activeNewAppUndo: NewAppAnswerUndo? {
        guard let undo = NewAppAnswerUndo.offered(newAppAnswer, bundle: newAppAnswer?.bundle ?? "", now: Date()),
              !NSRunningApplication.runningApplications(withBundleIdentifier: undo.bundle).isEmpty else { return nil }
        return undo
    }

    @objc private func undoNewAppAnswer() {
        if let undo = activeNewAppUndo { self.undo(undo) }
    }

    // Only in the profile the answer changed; another may be in use by now.
    func undo(_ undo: NewAppAnswerUndo) {
        if undo.undoesToKeepVisible {
            keepVisible(undo.bundle, inProfile: undo.profile)
        } else {
            stopKeepingVisible(undo.bundle, inProfile: undo.profile)
        }
    }

    // For Check Your Setup: how many icons the collapsed bar would hide, and
    // whether the engine can read the layout at all right now.
    var hiddenIconCountForSetupCheck: Int {
        #if HIDDENBAR_NATIVE_VISIBILITY
        return (menuBarEngine as? NativeVisibilityEngine)?.hidableIconCount ?? 0
        #else
        return 0
        #endif
    }

    // False until the engine has read the icons, and again after a change that may
    // have moved them, such as an app opening.
    var layoutIsReadableForSetupCheck: Bool? {
        #if HIDDENBAR_NATIVE_VISIBILITY
        guard let engine = menuBarEngine as? NativeVisibilityEngine else { return nil }
        return engine.layout != nil
        #else
        return nil
        #endif
    }

    var didLayoutReadFailForSetupCheck: Bool {
        #if HIDDENBAR_NATIVE_VISIBILITY
        guard let engine = menuBarEngine as? NativeVisibilityEngine else { return false }
        return engine.isStuckOpen
        #else
        return false
        #endif
    }

    var isArrowOnScreenForSetupCheck: Bool {
        MenuBarRescue.isReachable(
            arrowFrame: btnExpandCollapse.button?.window?.frame,
            screens: rescueScreens(preferring: btnExpandCollapse.button?.window?.screen?.displayID),
            isLTR: StatusItemPositions.isLayoutLTR
        )
    }

    // macOS 13–26, and only in an open bar: a hidden one got there with the
    // separator where it belongs.
    var isSeparatorMisplacedForSetupCheck: Bool {
        guard !MenuBarEngineFactory.usesNativeVisibility, !isCollapsed else { return false }
        return MenuBarOrder.isItemMisplaced(btnSeparate, onHiddenSideOf: btnExpandCollapse)
    }

    // Apps kept visible by bundle; Menu Bar Items lists them as Visible.
    var keptVisibleApps: Set<String> {
        newAppReporter?.keptVisibleApps ?? []
    }

    // Keeping an app visible adds it to the active profile, so undoing that takes it
    // out. Dragging its icon back later wouldn't add it again.
    func stopKeepingVisible(_ bundle: String, changingProfile: Bool = true) {
        stopKeepingVisible(bundle, inProfile: changingProfile ? profilesStore.profiles.active : nil)
    }

    private func stopKeepingVisible(_ bundle: String, inProfile profile: String?) {
        dropNewAppQuestion(bundle)
        dropNewAppUndo(bundle)
        newAppReporter?.resolveNewApp(bundle, keepVisible: false)
        remove(bundle, fromProfile: profile)
    }

    private func remove(_ bundle: String, fromProfile profile: String?) {
        guard let profile else { return }
        var profiles = profilesStore.profiles
        profiles.remove(bundle, from: profile)
        applyProfiles(profiles)
    }

    func keepVisible(_ bundle: String) {
        keepVisible(bundle, inProfile: profilesStore.profiles.active)
    }

    private func keepVisible(_ bundle: String, inProfile profile: String?) {
        dropNewAppQuestion(bundle)
        dropNewAppUndo(bundle)
        newAppReporter?.resolveNewApp(bundle, keepVisible: true)
        // With a profile active, keeping an app visible has to reach the profile.
        if let profile {
            var profiles = profilesStore.profiles
            profiles.add(bundle, to: profile)
            applyProfiles(profiles)
        }
    }

    // Decided again (by the undo or in Menu Bar Items), so the old answer has
    // nothing left to undo.
    private func dropNewAppUndo(_ bundle: String) {
        if newAppAnswer?.bundle == bundle {
            newAppAnswer = nil
        }
    }

    // Decided elsewhere (Menu Bar Items, the row's menu), so a question still
    // on screen would only undo it.
    private func dropNewAppQuestion(_ bundle: String) {
        newAppQueue.remove(bundle)
        guard newAppPrompt.bundleIdentifier == bundle else { return }
        newAppPrompt.hide()
        showNextNewAppPrompt()
    }
}

//MARK: - Alway hide feature
extension StatusBarController {
    private func setupAlwayHideStatusBar() {
        NotificationCenter.default.addObserver(self, selector: #selector(alwaysHiddenSectionToggled), name: .alwayHideToggle, object: nil)
        toggleStatusBarIfNeeded()
    }

    // Turning the section on shows its separator so it can be ⌘-dragged into
    // place; the saved "hide separators" state is reset to match, or the next
    // Option-click would only flip the preference and appear to do nothing.
    @objc private func alwaysHiddenSectionToggled() {
        if Preferences.alwaysHiddenSectionEnabled {
            Preferences.areSeparatorsHidden = false
        }
        toggleStatusBarIfNeeded()
    }

    private func toggleStatusBarIfNeeded() {
        alwaysHiddenWorkItem?.cancel()
        alwaysHiddenWorkItem = nil
        if let existing = btnAlwaysHidden {
            removeKeepingPosition(existing)
            btnAlwaysHidden = nil
        }
        let isEnabled = Preferences.alwaysHiddenSectionEnabled
        if isEnabled {
            // The others may have been dragged past its place while it was gone.
            StatusItemPositions.repairIfNeeded()
            let item = environment.statusBar.statusItem(withLength: 0)
            item.button?.image = imgIconLine
            item.button?.setAccessibilityLabel("Always-hidden separator".localized)
            item.button?.toolTip = "Always-hidden separator".localized
            item.button?.appearsDisabled = true
            item.autosaveName = environment.autosavePrefix + "hiddenbar_terminate"
            item.isVisible = true
            btnAlwaysHidden = item
        }
        if !isExpandedForCommand && !isSuspendedForCommand {
            commandDragSuspender?.resumeRestrictionAfterCommandDrag()
        }
        // Last, so the engine decides whether a new item stays in the bar. Also
        // when turned off, or it would go on hiding the section's icons.
        menuBarEngine.updateAlwaysHiddenSection(enabled: isEnabled, separatorHidden: false)
    }
}

private extension MenuBarProfiles.Location {
    init(_ location: CLLocation) {
        self.init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                  accuracy: location.horizontalAccuracy)
    }
}

// Location for profiles used at a place. Updates arrive only while some
// profile has a place; a hundred meters is plenty to tell home from work, and
// asks less of the hardware than a precise fix.
final class ProfileLocationMonitor: NSObject, CLLocationManagerDelegate {
    var onLocation: ((CLLocation) -> Void)?
    private let manager: CLLocationManager
    private var isMonitoring = false
    private var waiting: [UUID: (CLLocation?) -> Void] = [:]

    init(manager: CLLocationManager = CLLocationManager()) {
        self.manager = manager
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 50
    }

    var lastKnown: CLLocation? { manager.location.flatMap { Self.isUsable($0, maxAge: 10 * 60) ? $0 : nil } }

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }

    private var isAuthorized: Bool {
        manager.authorizationStatus == .authorizedAlways
    }

    func setMonitoring(_ monitoring: Bool) {
        isMonitoring = monitoring
        if monitoring && isAuthorized {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
            // Which calls off a request, too.
            if isAuthorized, !waiting.isEmpty { manager.requestLocation() }
        }
    }

    // A request can't be made while updates run. Starting those over reports where
    // the Mac is, also one that hasn't moved.
    private func requestFix() {
        guard isMonitoring else { return manager.requestLocation() }
        manager.stopUpdatingLocation()
        manager.startUpdatingLocation()
    }

    func currentLocation(_ completion: @escaping (CLLocation?) -> Void) {
        // While updates already run, a stationary Mac may not report again
        // (the distance filter), so a fix from the last two minutes answers.
        if isAuthorized, let recent = manager.location, Self.isUsable(recent, maxAge: 120) {
            return completion(recent)
        }
        let id = UUID()
        waiting[id] = completion
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestAlwaysAuthorization()
        case .denied, .restricted: finish(nil)
        default: requestFix()
        }
        giveUpLater(on: [id])
    }

    // Never leave the caller waiting: no fix in 30 seconds counts as none. A
    // permission prompt still open then starts it over once it's answered.
    private func giveUpLater(on ids: [UUID]) {
        guard manager.authorizationStatus != .notDetermined else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self else { return }
            ids.compactMap { self.waiting.removeValue(forKey: $0) }.forEach { $0(nil) }
        }
    }

    private func finish(_ location: CLLocation?) {
        let callbacks = waiting.values
        waiting = [:]
        callbacks.forEach { $0(location) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Also asks for those waiting.
        setMonitoring(isMonitoring)
        NotificationCenter.default.post(name: .locationPermissionChanged, object: nil)
        guard !waiting.isEmpty, manager.authorizationStatus != .notDetermined else { return }
        guard isAuthorized else { return finish(nil) }
        giveUpLater(on: Array(waiting.keys))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, Self.isUsable(location, maxAge: 10 * 60) else {
            // While updates run a better fix can still follow; otherwise this was
            // the only answer.
            if !isMonitoring { finish(nil) }
            return
        }
        finish(location)
        if isMonitoring { onLocation?(location) }
    }

    // A cached fix from long ago, or one only good to a kilometer or more, says
    // too little about where the Mac is now, and would save the wrong place.
    static func isUsable(_ location: CLLocation, maxAge: TimeInterval, now: Date = Date()) -> Bool {
        now.timeIntervalSince(location.timestamp) < maxAge
            && location.horizontalAccuracy >= 0 && location.horizontalAccuracy < 1000
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Running updates go on trying.
        if isMonitoring, (error as? CLError)?.code == .locationUnknown { return }
        finish(nil)
    }
}
