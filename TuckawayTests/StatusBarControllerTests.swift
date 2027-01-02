import AppKit
import CoreLocation
import XCTest
@testable import Tuckaway

// The controller's own wiring: which system event leads to which request to
// the engine. The real controller runs on a private status bar with throwaway
// settings, a scripted engine and hand-fired delays, so nothing shows in the
// developer's menu bar and no test waits.
final class StatusBarControllerTests: XCTestCase {
    private class FakeEngine: MenuBarEngine, PresentationModeProviding, ProfileApplying {
        var state = MenuBarEngineState.expanded {
            didSet {
                if state != oldValue { NotificationCenter.default.post(name: .menuBarEngineStateDidChange, object: self) }
            }
        }
        // Whether collapses succeed.
        var canCollapse = true
        var collapses = 0
        var expands = 0
        var invalidations = 0
        var alwaysHidden: (enabled: Bool, separatorHidden: Bool)?
        var profile: Set<String>?
        var visibleApps: [String]?
        var isPresenting = false {
            didSet {
                if isPresenting != oldValue { NotificationCenter.default.post(name: .menuBarEnginePresentingDidChange, object: self) }
            }
        }
        // As the native engine does when asked during a collapse.
        var startsPresentingOnExpand = false
        // As the native engine does when it has no layout to return to.
        var opensAfterPresenting = false

        var isArrangementValid = true
        var isAlwaysHiddenSeparatorPlaced = true
        // Still reading the icons, until the bar opens again.
        var isReadingIcons = false
        private var answer: ((CollapseResult) -> Void)?

        func collapse(completion: @escaping (CollapseResult) -> Void) {
            collapses += 1
            state = .calibrating
            answer = completion
            if !isReadingIcons { finishReading() }
        }
        func finishReading() {
            guard let answer else { return }
            self.answer = nil
            state = canCollapse ? .collapsed : .expanded
            answer(canCollapse ? .collapsed : .unavailable)
        }
        func expand() {
            expands += 1
            answer = nil
            state = .expanded
            if startsPresentingOnExpand { startsPresentingOnExpand = false; isPresenting = true }
        }
        func updateAlwaysHiddenSection(enabled: Bool, separatorHidden: Bool) { alwaysHidden = (enabled, separatorHidden) }
        func invalidateLayout() { invalidations += 1; answer = nil; state = .expanded }
        func setPresenting(_ presenting: Bool) {
            isPresenting = presenting
            if !presenting && opensAfterPresenting { state = .expanded }
        }
        func setProfile(_ apps: Set<String>?) { profile = apps }
        func readVisibleApps(completion: @escaping ([String]?) -> Void) { completion(visibleApps) }
    }

    // One that can also suspend native restrictions while ⌘ is held to drag icons.
    private final class CommandDragEngine: FakeEngine, CommandDragSuspending {
        var isHoldingRestriction = false
        private(set) var isCommandDragSuspended = false
        var suspendCalls = 0
        var resumeCalls = 0

        func suspendRestrictionForCommandDrag() {
            suspendCalls += 1
            isCommandDragSuspended = true
            isHoldingRestriction = false
        }

        func resumeRestrictionAfterCommandDrag() {
            guard isCommandDragSuspended else { return }
            resumeCalls += 1
            isCommandDragSuspended = false
            isHoldingRestriction = true
        }
    }

    // One that can also reveal icons, as the macOS 27 engine does.
    private final class RevealingEngine: FakeEngine, ActivityRevealing, HiddenAppReporting {
        var appsWatchedForActivity: Set<String> { [] }
        var revealed: Set<String> = [] { didSet { reveals += 1 } }
        var reveals = 0
        var cachedSections: Set<String> = []
        func setRevealedApps(_ bundles: Set<String>) { revealed = bundles }
        func isHiding(_ bundle: String) -> Bool { state == .collapsed && cachedSections.contains(bundle) }
        func hasCachedSection(for bundle: String) -> Bool { cachedSections.contains(bundle) }
    }

    // One whose hidden icons can be clicked.
    private final class PeekingEngine: FakeEngine, HiddenSectionPeeking {
        var hiddenItems: [MenuBarInventoryItem] = []
        let isPeeking = false
        var canPeek = false
        // As the real one, which opens the bar when macOS refuses or doesn't answer.
        var opensWhenPeekFails = false
        func peekHiddenSection(completion: @escaping (Bool) -> Void) {
            if !canPeek, opensWhenPeekFails { state = .expanded }
            completion(canPeek)
        }
        func endPeek() {}
        var quitChecks: [Bool] = []
        func leaveOutQuitApps(running: @escaping () -> Set<String>) {
            quitChecks = ["com.apple.finder", "com.example.quit"].map(running().contains)
        }
        var asked: [[MenuBarInventoryItem]] = []
        var whileReading: () -> Void = {}
        func refreshHiddenItemFrames(listed: [MenuBarInventoryItem], completion: @escaping ([MenuBarInventoryItem]) -> Void) {
            asked.append(listed)
            whileReading()
            completion(hiddenItems)
        }
    }

    // One that can also show the frontmost app's icon, as the macOS 27 engine does.
    private final class ActiveAppEngine: FakeEngine, ActiveAppShowing {
        var activeApp: String?
        var activeAppHistory: [String?] = []
        func setActiveApp(_ bundle: String?) {
            activeApp = bundle
            activeAppHistory.append(bundle)
        }
    }

    // One that asks about new apps.
    private final class AskingEngine: FakeEngine, NewMenuBarAppReporting, HiddenAppReporting {
        var onNewApps: (([String]) -> Void)?
        let keptVisibleApps: Set<String> = []
        var cachedSections: Set<String> = []
        var askedAgain: [Set<String>] = []
        func resolveNewApp(_ bundle: String, keepVisible: Bool) {}
        func reportUndecidedApps(among bundles: Set<String>) { askedAgain.append(bundles) }
        func isHiding(_ bundle: String) -> Bool { false }
        func hasCachedSection(for bundle: String) -> Bool { cachedSections.contains(bundle) }
    }

    // The App Store version's, which can only widen its separators.
    private final class SeparatorEngine: MenuBarEngine {
        var state = MenuBarEngineState.expanded
        var sectionUpdates = 0
        var collapses = 0
        var expands = 0
        var canCollapse = true
        var isArrangementValid = true
        let isAlwaysHiddenSeparatorPlaced = true
        func collapse(completion: @escaping (CollapseResult) -> Void) {
            collapses += 1
            state = canCollapse ? .collapsed : .expanded
            completion(canCollapse ? .collapsed : .unavailable)
        }
        func expand() { expands += 1; state = .expanded }
        func updateAlwaysHiddenSection(enabled: Bool, separatorHidden: Bool) { sectionUpdates += 1 }
        func invalidateLayout() {}
    }

    // The separate bar without a window.
    private final class FakeSeparateBar: HiddenItemsBarPanelController {
        var isShown = false
        override var isVisible: Bool { isShown }
        override var frame: CGRect { CGRect(x: 100, y: 100, width: 200, height: 30) }
        override func show(capture: HiddenItemsBarCapture, menuProvider: ((HiddenItemsBarItem) -> NSMenu?)?,
                           clickHandler: @escaping (CGFloat) -> Void) { isShown = true }
        override func hide() { isShown = false }
    }

    // Black, over the menu bar.
    private final class FakeCaptureShield: HiddenItemsBarCaptureShieldController {
        var isShown = false
        override func show(on screen: NSScreen, near expandCollapseFrame: CGRect, covering hiddenSectionFrame: CGRect?) { isShown = true }
        override func hide() { isShown = false }
    }

    private final class FakeFreeze: HiddenItemsBarFreezeController {
        var isShown = false
        override var isVisible: Bool { isShown }
        override func show(_ image: CGImage, frame: CGRect) { isShown = true }
        override func hide() { isShown = false }
    }

    private final class FakeIconSearch: HiddenIconSearchController {
        var isShown = false
        override var isVisible: Bool { isShown }
        override func hide() { isShown = false }
    }

    // The lost-arrow notice without its panel, which would show on the
    // developer's screen.
    private final class FakeArrowNotice: ArrowLostNoticeController {
        var isShown = false
        override var isVisible: Bool { isShown }
        override func show(below arrowFrame: CGRect, on screen: NSScreen, actions: Actions) { isShown = true }
        override func hide() { isShown = false }
    }

    private final class MenuTarget: NSObject {
        let onPick: () -> Void
        init(onPick: @escaping () -> Void) { self.onPick = onPick }
        @objc func pick() { onPick() }
    }

    // Per process: two checkouts tested at once would change each other's settings.
    // TestDefaults sweeps files with this prefix once they are old.
    private static let suiteName = "TuckawayUnitTests.StatusBarController.\(ProcessInfo.processInfo.processIdentifier)"
    // Not the names the installed copy's items have.
    private static let autosavePrefix = "tuckaway_tests_"

    // macOS forgets an item's saved position when it's removed.
    private final class FakeStatusBar: NSStatusBar {
        override func removeStatusItem(_ item: NSStatusItem) {
            Preferences.store.removeObject(forKey: StatusBarControllerTests.positionKey(item.autosaveName))
            super.removeStatusItem(item)
        }
    }

    private static func positionKey(_ name: String) -> String { "NSStatusItem Preferred Position \(name)" }

    private var engine: FakeEngine!
    private var controller: StatusBarController!
    private var delays: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    private var autoCollapse: (() -> Void)?
    private var autoCollapseTimer: Timer?
    private var isMouseInMenuBar = false
    private var isMouseButtonDown = false
    private var externalDisplays: Set<CGDirectDisplayID> = []
    private var separateBar: FakeSeparateBar!
    private var captureShield: FakeCaptureShield!
    private var canCaptureScreen = false
    private var arrowNotice: FakeArrowNotice!
    private var freeze: FakeFreeze!
    private var iconSearch: FakeIconSearch!
    private var beeps = 0
    private var screens = [StatusBarEnvironment.ScreenLayout(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))]
    private var mouseLocation = CGPoint.zero
    private var arrowFrame: CGRect?
    // Pictures asked for, which wait to be taken.
    private var captures: [(excludesOwnWindows: Bool, take: () -> Void)] = []
    private var canPicture = true
    private var appAge: TimeInterval?
    private var accessibilityRequests = 0
    private var preferencesOpened = 0
    private var canClickIcons = false
    private var isAccessibilityMissing = false
    // In place of a monitor of the user's input. Keeps its handler until stopped
    // so testTheControllerIsFreed still catches a handler that retains self.
    private final class InputMonitor: ClickObserving {
        private var handler: Any?
        var isStopped = false
        init(handler: Any) { self.handler = handler }
        func stop() {
            isStopped = true
            handler = nil
        }
    }
    private var inputMonitors: [InputMonitor] = []
    private var currentEvent: NSEvent?
    private var hitTests: [(point: CGPoint, answer: (AccessibilityHit?) -> Void)] = []
    private var liveFlags: NSEvent.ModifierFlags = []
    private var clicks: [CGPoint] = []
    private var uptime: TimeInterval = 100

    override func setUp() {
        super.setUp()
        let defaults = UserDefaults(suiteName: Self.suiteName)!
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults.register(defaults: AppDelegate.defaultPreferenceValues)
        Preferences.store = defaults
        engine = FakeEngine()
        separateBar = FakeSeparateBar()
        captureShield = FakeCaptureShield()
        canCaptureScreen = false
        arrowNotice = FakeArrowNotice()
        freeze = FakeFreeze()
        iconSearch = FakeIconSearch()
        mouseLocation = .zero
        arrowFrame = nil
        captures = []
        canPicture = true
        appAge = nil
        accessibilityRequests = 0
        preferencesOpened = 0
        canClickIcons = false
        clicks = []
        uptime = 100
        isAccessibilityMissing = false
        currentEvent = nil
        hitTests = []
        liveFlags = []
        inputMonitors = []
    }

    override func tearDown() {
        controller = nil
        engine = nil
        delays = []
        autoCollapse = nil
        inputMonitors = []
        Preferences.store.removePersistentDomain(forName: Self.suiteName)
        Preferences.store = Preferences.ownStore
        super.tearDown()
    }

    private func environment(engine: MenuBarEngine) -> StatusBarEnvironment {
        var environment = StatusBarEnvironment()
        environment.statusBar = FakeStatusBar()
        environment.autosavePrefix = Self.autosavePrefix
        environment.makeEngine = { _ in engine }
        environment.after = { [unowned self] delay, work in
            // The tests' clicks are never too close together.
            if delay == StatusBarController.rapidClickDelay { return work.perform() }
            delays.append((delay, work))
        }
        environment.autoCollapseTimer = { [unowned self] delay, fire in
            autoCollapse = fire
            let timer = Timer(timeInterval: delay, repeats: false) { _ in }
            autoCollapseTimer = timer
            return timer
        }
        environment.isMouseInMenuBar = { [unowned self] in isMouseInMenuBar }
        environment.isMouseButtonDown = { [unowned self] in isMouseButtonDown }
        environment.externalDisplays = { [unowned self] in externalDisplays }
        environment.isAccessibilityMissing = { [unowned self] in isAccessibilityMissing }
        environment.showPreferences = { [unowned self] in preferencesOpened += 1 }
        environment.currentEvent = { [unowned self] in currentEvent }
        func watch(_ handler: Any) -> InputMonitor {
            let monitor = InputMonitor(handler: handler)
            inputMonitors.append(monitor)
            return monitor
        }
        environment.addGlobalMonitor = { _, handler in watch(handler) }
        environment.addLocalMonitor = { _, handler in watch(handler) }
        environment.observeClicks = { _, handler in watch(handler) }
        environment.removeMonitor = { ($0 as? InputMonitor)?.stop() }
        environment.liveModifierFlags = { [unowned self] in liveFlags }
        environment.uptime = { [unowned self] in uptime }
        environment.hitTest = { [unowned self] in hitTests.append(($0, $1)) }
        environment.frontmostApp = { (pid: 7, isRegular: true) }
        environment.canClickIcons = { [unowned self] in canClickIcons }
        environment.click = { [unowned self] in clicks.append($0) }
        environment.requestAccessibility = { [unowned self] in accessibilityRequests += 1 }
        environment.mouseLocation = { [unowned self] in mouseLocation }
        environment.makeSeparateBar = { [unowned self] in separateBar }
        environment.makeCaptureShield = { [unowned self] in captureShield }
        environment.canCaptureScreen = { [unowned self] in canCaptureScreen }
        environment.hiddenItemsCapture = {
            NSScreen.screens.first.map {
                HiddenItemsBarCapture(items: [], screen: $0, separatorFrame: .zero, menuBarOverlayFrame: .zero, prefersDarkBackground: false)
            }
        }
        environment.captureStrip = { [unowned self] strip, _, excludesOwnWindows, completion in
            captures.append((excludesOwnWindows, { [unowned self] in completion(canPicture ? picture(of: strip) : nil, 1) }))
        }
        environment.makeFreeze = { [unowned self] in freeze }
        environment.makeIconSearch = { [unowned self] in iconSearch }
        environment.arrowFrame = { [unowned self] _ in arrowFrame }
        environment.appAge = { [unowned self] _ in appAge }
        environment.beep = { [unowned self] in beeps += 1 }
        environment.screenLayout = { [unowned self] in screens }
        environment.makeArrowNotice = { [unowned self] in arrowNotice }
        return environment
    }

    // Starts the controller and lets its first collapse happen.
    private func launch(collapsed: Bool = true) {
        controller = StatusBarController(environment: environment(engine: engine))
        guard collapsed else { return }
        // Without a screen for its items the controller stops waiting for them.
        for _ in 0...20 where engine.collapses == 0 { fireLastDelay() }
        delays = []
        engine.collapses = 0
    }

    private func fireLastDelay() {
        delays.last?.work.perform()
    }

    // In-process only; the screen-lock notification is system-wide, and
    // posting it would reach the installed Tuckaway.
    private func postToWorkspace(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
    }

    private func displaysChange() {
        screens[0].frame.size.width += 1
        screenParametersChange()
    }

    // macOS also posts it when the displays are as they were.
    private func screenParametersChange() {
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    }

    // MARK: Launch

    func testTheBarIsHiddenAfterLaunch() {
        launch(collapsed: false)
        XCTAssertEqual(engine.collapses, 0, "not before macOS has placed the items")
        for _ in 0...20 where engine.collapses == 0 { fireLastDelay() }
        XCTAssertEqual(engine.collapses, 1)
        XCTAssertEqual(engine.state, .collapsed)
    }

    // MARK: Wake, displays and Spaces

    func testWakingWhileHiddenHidesAgain() {
        launch()
        postToWorkspace(NSWorkspace.didWakeNotification)
        XCTAssertEqual(engine.invalidations, 1)
        XCTAssertEqual(engine.state, .expanded)
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testWakingWithAnOpenBarLeavesItOpen() {
        launch()
        controller.expandCollapseIfNeeded()
        delays = []
        postToWorkspace(NSWorkspace.didWakeNotification)
        XCTAssertTrue(delays.isEmpty)
        XCTAssertEqual(engine.collapses, 0)
    }

    // The supervisor hides a bar that opened without being told first.
    func testABarTheUserOpensStaysOpen() {
        launch()
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)
        for (_, work) in delays where !work.isCancelled { work.perform() }
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.collapses, 0)
    }

    func testAnExternalDisplayHoldsTheBarOpenUntilItGoes() {
        Preferences.expandWhenExternalDisplayConnected = true
        launch()
        externalDisplays = [2]
        displaysChange()
        XCTAssertEqual(engine.state, .expanded)
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded, "the retry must not close it")

        externalDisplays = []
        displaysChange()
        XCTAssertEqual(engine.collapses, 0, "the arrow is still where the display was")
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // Auto-collapse hid it all the same, and it stayed hidden.
    func testAnExternalDisplayAlsoHoldsABarThatWasOpen() throws {
        Preferences.expandWhenExternalDisplayConnected = true
        Preferences.isAutoHide = true
        launch()
        controller.expandCollapseIfNeeded()
        externalDisplays = [2]
        displaysChange()
        externalDisplays = [2, 3]
        displaysChange()
        XCTAssertFalse(try XCTUnwrap(autoCollapseTimer).isValid)
        try XCTUnwrap(autoCollapse)()
        XCTAssertEqual(engine.state, .expanded)
        delays = []
        externalDisplays = []
        displaysChange()
        for (_, work) in delays where !work.isCancelled { work.perform() }
        XCTAssertEqual(engine.state, .expanded, "the user opened it")
        XCTAssertTrue(try XCTUnwrap(autoCollapseTimer).isValid, "but not for good")
        try XCTUnwrap(autoCollapse)()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testABarOpenedForADisplayHidesOnceTheLastOneGoes() {
        Preferences.expandWhenExternalDisplayConnected = true
        launch()
        for displays in [[2], [2, 3], []] as [Set<CGDirectDisplayID>] {
            externalDisplays = displays
            displaysChange()
        }
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testTurningTheExternalDisplayOptionOnHoldsAnOpenBar() throws {
        Preferences.isAutoHide = true
        externalDisplays = [2]
        launch()
        controller.expandCollapseIfNeeded()
        Preferences.expandWhenExternalDisplayConnected = true
        try XCTUnwrap(autoCollapse)()
        XCTAssertEqual(engine.state, .expanded)
    }

    // An update message left open held up hiding for as long.
    func testTheBarAlsoHidesWhileAnAlertIsOpen() {
        let timer = StatusBarEnvironment().autoCollapseTimer(1000) {}
        defer { timer.invalidate() }
        let modes: [RunLoop.Mode: Bool] = [.default: true, .modalPanel: true, .eventTracking: false]
        for (mode, fires) in modes {
            XCTAssertEqual(CFRunLoopContainsTimer(CFRunLoopGetMain(), timer, CFRunLoopMode(mode.rawValue as CFString)), fires, mode.rawValue)
        }
    }

    // ⌘ goes down first and opens the bar for dragging; the shortcut then hid it.
    func testAShortcutWithCommandOverTheMenuBarShowsTheIcons() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
        }
        launch()
        isMouseInMenuBar = true
        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(engine.state, .expanded)
        delays = []
        controller.toggleFromShortcut()
        controller.handleCommandKeyEvent(try command([]))
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertTrue(delays.isEmpty, "letting go of ⌘ doesn't hide it either")
        controller.toggleFromShortcut()
        XCTAssertEqual(engine.state, .collapsed)

        // With the separate bar open, it's to close that.
        separateBar.isShown = true
        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(engine.state, .expanded)
        liveFlags = [.command, .shift]
        controller.toggleFromShortcut()
        XCTAssertEqual(engine.state, .collapsed)
        // ⇧ goes up first.
        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(engine.state, .collapsed)
        controller.handleCommandKeyEvent(try command([]))
        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(engine.state, .expanded, "a new press")

        // Pressed after presentation mode began, it ends that as always.
        controller.togglePresentationMode()
        controller.toggleFromShortcut()
        XCTAssertFalse(controller.isPresenting)
        // Let go while ⌘ still holds the bar open, which counts as well.
        controller.handleCommandKeyEvent(try command([]))
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .collapsed)
        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(engine.state, .expanded)
    }

    func testUnpluggingADisplayWaitsForMenuBarItemsToClose() {
        Preferences.expandWhenExternalDisplayConnected = true
        launch()
        externalDisplays = [2]
        displaysChange()
        controller.prepareForItemManagement { _ in }
        delays = []
        externalDisplays = []
        displaysChange()
        fireLastDelay()
        XCTAssertEqual(engine.collapses, 0, "the icons are being arranged")
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testADisplayThatComesBackMeanwhileKeepsTheBarOpen() {
        Preferences.expandWhenExternalDisplayConnected = true
        launch()
        externalDisplays = [2]
        displaysChange()
        controller.prepareForItemManagement { _ in }
        externalDisplays = []
        displaysChange()
        externalDisplays = [3]
        displaysChange()
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
    }

    func testOpeningMenuBarItemsOnlyPutsOffAHideThatWasComing() {
        launch()
        postToWorkspace(NSWorkspace.didWakeNotification)
        controller.prepareForItemManagement { _ in }
        delays = []
        controller.endItemManagement()
        // Straight back in.
        controller.prepareForItemManagement { _ in }
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testOpeningMenuBarItemsWhileTheBarIsHidingOnlyPutsItOff() {
        launch(collapsed: false)
        engine.state = .calibrating
        controller.prepareForItemManagement { _ in }
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // Auto-collapse is off, so nothing else would hide it.
    func testAHiddenBarIsHiddenAgainAfterMenuBarItems() {
        launch()
        controller.prepareForItemManagement { _ in }
        XCTAssertEqual(engine.state, .expanded)
        // Hidden with the arrow, then the lists are read again.
        controller.expandCollapseIfNeeded()
        controller.prepareForItemManagement { _ in }
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // With auto-collapse off it stayed open.
    func testABarHiddenInMenuBarItemsIsHiddenAfterHoldingCommandOverIt() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        Preferences.isAutoHide = false
        // ⌘ goes up before Menu Bar Items closes, or after.
        for releasesFirst in [true, false] {
            engine = FakeEngine()
            launch()
            controller.prepareForItemManagement { _ in }
            controller.expandCollapseIfNeeded()
            isMouseInMenuBar = true
            try command(.command)
            XCTAssertEqual(engine.state, .expanded)
            delays = []
            if releasesFirst { try command([]) }
            XCTAssertTrue(delays.isEmpty, "not under the icons being arranged")
            controller.endItemManagement()
            if !releasesFirst { try command([]) }
            isMouseInMenuBar = false
            fireLastDelay()
            XCTAssertEqual(engine.state, .collapsed)
        }
        // Shown with the arrow after that, it stays.
        controller.prepareForItemManagement { _ in }
        controller.expandCollapseIfNeeded()
        isMouseInMenuBar = true
        try command(.command)
        try command([])
        controller.expandCollapseIfNeeded()
        controller.expandCollapseIfNeeded()
        delays = []
        controller.endItemManagement()
        for (_, work) in delays where !work.isCancelled { work.perform() }
        XCTAssertEqual(engine.state, .expanded)
    }

    // The lists are read again before the icons are: the display held it open again.
    func testABarADisplayHeldOpenIsHiddenAfterMenuBarItemsIfTheUserHidIt() {
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        launch()
        XCTAssertEqual(engine.state, .expanded)
        controller.prepareForItemManagement { _ in }
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .calibrating)
        controller.prepareForItemManagement { _ in }
        XCTAssertEqual(engine.state, .expanded)
        engine.isReadingIcons = false
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testAnOpenBarStaysOpenAfterMenuBarItems() {
        launch()
        controller.expandCollapseIfNeeded()
        controller.prepareForItemManagement { _ in }
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
    }

    func testMenuBarItemsOpenedDuringLaunchOnlyPutsOffTheFirstHide() {
        launch(collapsed: false)
        controller.prepareForItemManagement { _ in }
        for _ in 0...20 { fireLastDelay() }
        XCTAssertEqual(engine.collapses, 0)
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // Hiding the bar would take the icon being moved out from under the drag.
    func testClosingMenuBarItemsWaitsForItsMoves() {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        var ends = 0
        manager.endItemManagement = { ends += 1 }
        manager.viewWillDisappear()
        XCTAssertEqual(ends, 1)
        manager.movesInFlight = 2
        manager.viewWillDisappear()
        manager.moveDidFinish()
        XCTAssertEqual(ends, 1)
        manager.moveDidFinish()
        XCTAssertEqual(ends, 2)
    }

    // Switching to another Settings tab fades this one out in a window that stays.
    func testLeavingMenuBarItemsForAnotherTabWaitsForItsMovesToo() {
        final class ShownWindow: NSWindow { override var isVisible: Bool { true } }
        let manager = MenuBarItemManagerViewController()
        let window = ShownWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(manager.view)
        var ends = 0
        manager.endItemManagement = { ends += 1 }
        manager.viewDidAppear()
        manager.movesInFlight = 1
        manager.viewWillDisappear()
        manager.moveDidFinish()
        XCTAssertEqual(ends, 1)
    }

    func testAChoiceMadeDuringLaunchInMenuBarItemsStays() {
        launch(collapsed: false)
        controller.prepareForItemManagement { _ in }
        controller.expandCollapseIfNeeded()
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)
        for (_, work) in delays { work.perform() }
        for _ in 0...20 { fireLastDelay() }
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
    }

    func testAHideThatComesUpInMenuBarItemsIsMadeAfterwards() {
        launch()
        controller.prepareForItemManagement { _ in }
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .collapsed)
        postToWorkspace(NSWorkspace.didWakeNotification)
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testABarOpenedInMenuBarItemsStaysOpenAfterwards() {
        launch()
        postToWorkspace(NSWorkspace.didWakeNotification)
        controller.prepareForItemManagement { _ in }
        controller.expandCollapseIfNeeded()
        controller.expandCollapseIfNeeded()
        delays = []
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
    }

    func testARetryWaitsWhileThePointerIsInTheSeparateBar() {
        launch()
        postToWorkspace(NSWorkspace.didWakeNotification)
        separateBar.isShown = true
        mouseLocation = CGPoint(x: 150, y: 110)
        fireLastDelay()
        XCTAssertEqual(engine.collapses, 0)
        XCTAssertTrue(separateBar.isShown)
        mouseLocation = .zero
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testGrantingAccessWaitsForMenuBarItemsToClose() {
        isAccessibilityMissing = true
        launch()
        controller.prepareForItemManagement { _ in }
        delays = []
        isAccessibilityMissing = false
        NotificationCenter.default.post(name: .accessibilityPermissionChanged, object: nil)
        XCTAssertEqual(engine.collapses, 0)
        controller.endItemManagement()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // The timer from the moment the bar opened used to close it.
    func testAutoCollapseLeavesABarADisplayHoldsOpen() {
        Preferences.expandWhenExternalDisplayConnected = true
        launch()
        externalDisplays = [2]
        displaysChange()
        XCTAssertNotNil(autoCollapse)
        autoCollapse?()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.collapses, 0)
    }

    // The app that just opened often comes forward too, before its icon is there.
    func testAnAppComingForwardDoesNotHideTheBarBeforeThingsSettle() throws {
        Preferences.autoCollapseOnFocusChange = true
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        launch()
        postToWorkspace(NSWorkspace.didWakeNotification)
        func activate() {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                       userInfo: [NSWorkspace.applicationUserInfoKey: finder])
        }
        activate()
        XCTAssertEqual(engine.collapses, 0)
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
        controller.expandCollapseIfNeeded()
        activate()
        XCTAssertEqual(engine.state, .collapsed, "at once otherwise")

        controller.expandCollapseIfNeeded()
        delays = []
        appAge = 1
        activate()
        XCTAssertEqual(engine.state, .expanded, "an app that just opened")
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // Right after a wake the bar is open only because it waits to hide again.
    func testADisplayConnectingRightAfterAWakeHoldsTheBarOpen() {
        Preferences.expandWhenExternalDisplayConnected = true
        launch()
        postToWorkspace(NSWorkspace.didWakeNotification)
        externalDisplays = [2]
        displaysChange()
        delays.forEach { $0.work.perform() }
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.collapses, 0)
    }

    // The same notification comes for a new resolution or arrangement.
    func testAResolutionChangeDoesNotReopenABarTheUserClosed() {
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        launch()
        XCTAssertEqual(engine.state, .expanded, "held open by the display that was there at launch")
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .collapsed)
        displaysChange()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)

        externalDisplays = [2, 3]
        displaysChange()
        XCTAssertEqual(engine.state, .expanded, "a second one connecting does")
    }

    private func performDelays() {
        let due = delays
        delays = []
        for (_, work) in due where !work.isCancelled { work.perform() }
    }

    // Held open by the display that was there at launch.
    private func launchWithADisplay(autoCollapse: Bool = false) {
        Preferences.isAutoHide = autoCollapse
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        engine = FakeEngine()
        launch()
        XCTAssertEqual(engine.state, .expanded)
    }

    // The display's hold counted again, and it stayed open.
    func testHidingABarADisplayHoldsOpenCountsIfItsCutShort() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        let changes: [() -> Void] = [
            { self.postToWorkspace(NSWorkspace.didWakeNotification) },
            { self.controller.runningApplicationsChanged(launched: [finder]) },
            { self.displaysChange() },
        ]
        for (number, change) in changes.enumerated() {
            // Nobody hid it.
            launchWithADisplay()
            change()
            performDelays()
            XCTAssertEqual(engine.state, .expanded, "\(number)")

            engine.isReadingIcons = true
            controller.expandCollapseIfNeeded()
            XCTAssertEqual(engine.state, .calibrating)
            change()
            XCTAssertEqual(engine.state, .expanded)
            engine.isReadingIcons = false
            performDelays()
            XCTAssertEqual(engine.state, .collapsed, "\(number)")
        }
    }

    func testADisplayThatConnectsWhileTheBarHidesOpensIt() {
        launchWithADisplay()
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        engine.isReadingIcons = false
        externalDisplays = [2, 3]
        displaysChange()
        performDelays()
        XCTAssertEqual(engine.state, .expanded)
    }

    func testLeavingAFullScreenSpaceHidesABarADisplayHeldOpen() {
        launchWithADisplay()
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)
        engine.canCollapse = true
        performDelays()
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        performDelays()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // The hide that failed came before the display that connected.
    func testLeavingAFullScreenSpaceKeepsABarADisplayHoldsOpen() {
        launchWithADisplay()
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        externalDisplays = [2, 3]
        displaysChange()
        engine.canCollapse = true
        performDelays()
        // Nothing is being hidden now.
        postToWorkspace(NSWorkspace.didWakeNotification)
        performDelays()
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        performDelays()
        XCTAssertEqual(engine.state, .expanded)
    }

    // Nothing failed, so there is nothing to try again and the display goes on
    // holding the bar: unplugging it hides the bar.
    func testSwitchingSpacesDoesntEndADisplaysHold() {
        // Showing the separators stops the hide, or it fails only afterwards.
        for isStopped in [true, false] {
            launchWithADisplay()
            engine.isReadingIcons = true
            controller.expandCollapseIfNeeded()
            if isStopped { controller.showHideSeparatorsAndAlwayHideArea() }
            postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
            if !isStopped {
                engine.canCollapse = false
                engine.finishReading()
            }
            XCTAssertEqual(engine.state, .expanded)
            engine.isReadingIcons = false
            engine.canCollapse = true
            performDelays()
            XCTAssertEqual(engine.state, .expanded)
            externalDisplays = []
            displaysChange()
            performDelays()
            XCTAssertEqual(engine.state, .collapsed)
        }
    }

    // The one that failed was before the display.
    func testAHideStoppedAfterAnEarlierOneFailedIsntTriedAgain() throws {
        try stopAHideAfterAnEarlierOneFailed { self.controller.showHideSeparatorsAndAlwayHideArea() }
    }

    func testAHideStoppedByAShortcutWithCommandIsntTriedAgain() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        try stopAHideAfterAnEarlierOneFailed {
            self.isMouseInMenuBar = true
            try command(.command)
            self.liveFlags = .command
            self.controller.toggleFromShortcut()
            self.liveFlags = []
            try command([])
            self.isMouseInMenuBar = false
        }
    }

    private func stopAHideAfterAnEarlierOneFailed(_ stop: () throws -> Void) throws {
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        for display in [[2], []] as [Set<CGDirectDisplayID>] {
            externalDisplays = []
            engine = FakeEngine()
            launch()
            controller.expandCollapseIfNeeded()
            performDelays()
            engine.canCollapse = false
            controller.expandCollapseIfNeeded()
            performDelays()
            externalDisplays = display
            displaysChange()
            engine.canCollapse = true
            engine.isReadingIcons = true
            controller.expandCollapseIfNeeded()
            try stop()
            XCTAssertEqual(engine.state, .expanded, "\(display)")
            engine.isReadingIcons = false
            performDelays()
            postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
            performDelays()
            XCTAssertEqual(engine.state, .expanded, "\(display)")
        }
    }

    // The hide before failed while the display held the bar.
    func testAHideStoppedAfterOneFailedUnderADisplayIsntTriedAgain() {
        launchWithADisplay()
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        performDelays()
        engine.canCollapse = true
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        controller.showHideSeparatorsAndAlwayHideArea()
        engine.isReadingIcons = false
        performDelays()
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        performDelays()
        XCTAssertEqual(engine.state, .expanded)
    }

    // The user hides the bar before Tuckaway does at launch, and stops that.
    func testAHideStoppedBeforeTheOneAtLaunchKeepsTheBarOpen() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        let stops: [() throws -> Void] = [
            { self.controller.showHideSeparatorsAndAlwayHideArea() },
            {
                self.isMouseInMenuBar = true
                try command(.command)
                self.controller.toggleFromShortcut()
                try command([])
                self.isMouseInMenuBar = false
            },
        ]
        Preferences.expandWhenExternalDisplayConnected = true
        for display in [[2], []] as [Set<CGDirectDisplayID>] {
            for (number, stop) in stops.enumerated() {
                Preferences.isAutoHide = false
                externalDisplays = display
                engine = FakeEngine()
                launch(collapsed: false)
                engine.isReadingIcons = true
                controller.expandCollapseIfNeeded()
                XCTAssertEqual(engine.state, .calibrating)
                try stop()
                engine.isReadingIcons = false
                for _ in 0...21 { performDelays() }
                XCTAssertEqual(engine.state, .expanded, "\(display) \(number)")
                XCTAssertEqual(engine.collapses, 1, "\(display) \(number)")
                Preferences.isAutoHide = true
                autoCollapse?()
                XCTAssertEqual(engine.state, display.isEmpty ? .collapsed : .expanded, "\(display) \(number)")
            }
        }
    }

    // Cut short or held up by ⌘, it's still the user's.
    func testAHideTheUserAskedForBeforeTheOneAtLaunchStays() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        let interruptions: [() throws -> Void] = [
            {},
            { self.postToWorkspace(NSWorkspace.didWakeNotification) },
            {
                self.isMouseInMenuBar = true
                try command(.command)
                try command([])
                self.isMouseInMenuBar = false
            },
        ]
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        for (number, interrupt) in interruptions.enumerated() {
            engine = FakeEngine()
            launch(collapsed: false)
            engine.isReadingIcons = true
            controller.expandCollapseIfNeeded()
            try interrupt()
            engine.isReadingIcons = false
            engine.finishReading()
            for _ in 0...21 { performDelays() }
            XCTAssertEqual(engine.state, .collapsed, "\(number)")
        }
    }

    func testABarShownAgainBeforeTheHideAtLaunchStaysOpen() {
        Preferences.isAutoHide = false
        launch(collapsed: false)
        controller.expandCollapseIfNeeded()
        delays.filter { $0.delay == StatusBarController.rapidClickDelay }.forEach { $0.work.perform() }
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)
        for _ in 0...21 { performDelays() }
        XCTAssertEqual(engine.state, .expanded)
    }

    // The separators are hidden at launch too, which opens an open bar again.
    func testTheTimerAtLaunchDoesntStopTheUsersHide() throws {
        Preferences.isAutoHide = false
        Preferences.areSeparatorsHidden = true
        // It's the first one, or the bar was hidden and shown before.
        for isFirst in [true, false] {
            engine = FakeEngine()
            launch(collapsed: false)
            let timer = try XCTUnwrap(delays.last { $0.delay == 1 }).work
            func toggle() {
                delays.filter { $0.delay == StatusBarController.rapidClickDelay }.forEach { $0.work.perform() }
                controller.expandCollapseIfNeeded()
            }
            if !isFirst { toggle(); toggle() }
            engine.isReadingIcons = true
            toggle()
            XCTAssertEqual(engine.state, .calibrating)
            timer.perform()
            // It waits for macOS to place the items.
            for _ in 0...21 { delays.last { $0.delay == 0.25 }?.work.perform() }
            XCTAssertEqual(engine.state, .calibrating, "\(isFirst)")
            XCTAssertEqual(engine.alwaysHidden?.separatorHidden, true)
            engine.finishReading()
            XCTAssertEqual(engine.state, .collapsed, "\(isFirst)")
        }
    }

    func testTheTimerAtLaunchWaitsForCommand() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        Preferences.isAutoHide = false
        // It fires with ⌘ down, or in the second after.
        for release in [false, true] {
            engine = FakeEngine()
            launch(collapsed: false)
            let timer = try XCTUnwrap(delays.last { $0.delay == 1 }).work
            engine.isReadingIcons = true
            controller.expandCollapseIfNeeded()
            isMouseInMenuBar = true
            try command(.command)
            engine.isReadingIcons = false
            if release { try command([]) }
            timer.perform()
            // It waits for macOS to place the items.
            for _ in 0...21 { delays.last { $0.delay == 0.25 }?.work.perform() }
            XCTAssertEqual(engine.state, .expanded, "\(release)")
            XCTAssertEqual(engine.collapses, 1, "\(release)")
            if !release { try command([]) }
            isMouseInMenuBar = false
            delays.last { $0.delay == 1 }?.work.perform()
            XCTAssertEqual(engine.state, .collapsed, "\(release)")
        }
    }

    // The display came before the hide at launch, so nobody had left the bar open.
    func testUnpluggingADisplayThatConnectedAfterAHideFailedAtLaunchHidesTheBar() throws {
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        // Leaving a full-screen Space tries the failed hide again, or only the timer does.
        for isRetried in [true, false] {
            externalDisplays = []
            engine = FakeEngine()
            launch(collapsed: false)
            let timer = try XCTUnwrap(delays.last { $0.delay == 1 }).work
            engine.canCollapse = false
            controller.expandCollapseIfNeeded()
            externalDisplays = [2]
            displaysChange()
            engine.canCollapse = true
            delays = []
            if isRetried { postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification) }
            let retry = delays.last?.work
            XCTAssertEqual(retry != nil, isRetried)
            timer.perform()
            for _ in 0...21 { delays.last { $0.delay == 0.25 }?.work.perform() }
            retry?.perform()
            XCTAssertEqual(engine.state, .expanded, "\(isRetried)")
            externalDisplays = []
            displaysChange()
            delays.last { $0.delay == CollapseSupervisor.settleDelay }?.work.perform()
            XCTAssertEqual(engine.state, .collapsed, "\(isRetried)")
        }
    }

    func testUnpluggingADisplayThatConnectedUnderCommandHidesTheBar() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        // During a hide before the one at launch, or with the bar hidden since.
        for isAtLaunch in [true, false] {
            externalDisplays = []
            engine = FakeEngine()
            launch(collapsed: !isAtLaunch)
            let timer = delays.last { $0.delay == 1 }?.work
            if isAtLaunch {
                engine.isReadingIcons = true
                controller.expandCollapseIfNeeded()
            }
            isMouseInMenuBar = true
            try command(.command)
            engine.isReadingIcons = false
            externalDisplays = [2]
            displaysChange()
            timer?.perform()
            for _ in 0...21 { delays.last { $0.delay == 0.25 }?.work.perform() }
            XCTAssertEqual(engine.state, .expanded, "\(isAtLaunch)")
            try command([])
            isMouseInMenuBar = false
            performDelays()
            XCTAssertEqual(engine.state, .expanded, "\(isAtLaunch)")
            externalDisplays = []
            displaysChange()
            performDelays()
            XCTAssertEqual(engine.state, .collapsed, "\(isAtLaunch)")
        }
    }

    // The stopped hide isn't owed when Menu Bar Items closes later.
    func testAHideTheSeparatorsStoppedLeavesTheDisplaysHold() {
        launchWithADisplay()
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        engine.canCollapse = true
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        controller.showHideSeparatorsAndAlwayHideArea()
        engine.isReadingIcons = false
        isAccessibilityMissing = true
        NotificationCenter.default.post(name: .accessibilityPermissionChanged, object: nil)
        controller.prepareForItemManagement { _ in }
        isAccessibilityMissing = false
        NotificationCenter.default.post(name: .accessibilityPermissionChanged, object: nil)
        controller.endItemManagement()
        performDelays()
        XCTAssertEqual(engine.state, .expanded)
    }

    // ⌘ goes down in one Space and the shortcut follows in the next.
    func testAShortcutStopsARetryThatIsWaiting() throws {
        Preferences.isAutoHide = false
        launch()
        controller.expandCollapseIfNeeded()
        performDelays()
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        performDelays()
        engine.canCollapse = true
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        isMouseInMenuBar = true
        controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        controller.toggleFromShortcut()
        isMouseInMenuBar = false
        engine.isReadingIcons = false
        performDelays()
        XCTAssertEqual(engine.state, .expanded)
    }

    // After that many failures its timer doesn't start when the bar opens.
    func testAutoCollapseGoesOnAfterTheSeparatorsStopAHide() throws {
        Preferences.isAutoHide = true
        launch()
        controller.expandCollapseIfNeeded()
        engine.canCollapse = false
        for _ in 0..<CollapseSupervisor.maxFailures {
            performDelays()
            controller.expandCollapseIfNeeded()
        }
        performDelays()
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        autoCollapse = nil
        controller.showHideSeparatorsAndAlwayHideArea()
        engine.isReadingIcons = false
        engine.canCollapse = true
        try XCTUnwrap(autoCollapse)()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // It only beeps.
    func testSeparatorsThatCantBeHiddenDontStopAHide() {
        Preferences.isAutoHide = false
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = false
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        engine.isAlwaysHiddenSeparatorPlaced = false
        engine.isReadingIcons = true
        launch()
        controller.showHideSeparatorsAndAlwayHideArea()
        XCTAssertEqual(engine.state, .calibrating)
    }

    func testLockingDuringLaunchDoesntOpenTheBarForADisplay() {
        Preferences.isAutoHide = false
        Preferences.collapseWhenLocked = true
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        // Before the hide at launch, or during it.
        for isHiding in [false, true] {
            engine = FakeEngine()
            engine.isReadingIcons = isHiding
            launch(collapsed: isHiding)
            postToWorkspace(NSWorkspace.screensDidSleepNotification)
            engine.finishReading()
            XCTAssertEqual(engine.state, .collapsed, "\(isHiding)")
            for _ in 0...21 { performDelays() }
            XCTAssertEqual(engine.state, .collapsed, "\(isHiding)")
        }
    }

    func testTurningTheExternalDisplayOptionOnDuringAHideOpensTheBar() {
        Preferences.isAutoHide = false
        externalDisplays = [2]
        launch()
        controller.expandCollapseIfNeeded()
        performDelays()
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        Preferences.expandWhenExternalDisplayConnected = true
        XCTAssertEqual(engine.state, .expanded)
        engine.finishReading()
        engine.isReadingIcons = false
        performDelays()
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        performDelays()
        XCTAssertEqual(engine.state, .expanded)
        Preferences.expandWhenExternalDisplayConnected = false
        XCTAssertEqual(engine.state, .collapsed, "the user was hiding it")
    }

    // The icons hid under the pointer.
    func testHoldingCommandOverABarThatIsHidingOpensItUntilItsLetGo() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        // With a display holding it, the user's hide still counts.
        for display in [[], [2]] as [Set<CGDirectDisplayID>] {
            isMouseInMenuBar = false
            launchWithADisplay()
            if display.isEmpty {
                Preferences.expandWhenExternalDisplayConnected = false
                controller.expandCollapseIfNeeded()
                performDelays()
            }
            XCTAssertEqual(engine.state, .expanded)
            engine.isReadingIcons = true
            controller.expandCollapseIfNeeded()
            performDelays()
            isMouseInMenuBar = true
            try command(.command)
            engine.finishReading()
            performDelays()
            XCTAssertEqual(engine.state, .expanded, "\(display)")
            engine.isReadingIcons = false
            try command([])
            isMouseInMenuBar = false
            performDelays()
            XCTAssertEqual(engine.state, .collapsed, "\(display)")
        }
        isMouseInMenuBar = true
        controller.expandCollapseIfNeeded()
        performDelays()
        engine.isReadingIcons = true
        controller.expandCollapseIfNeeded()
        performDelays()
        try command(.command)
        controller.toggleFromShortcut()
        XCTAssertEqual(engine.state, .expanded, "a shortcut with ⌘ in it")
    }

    // The user's first hide was taken for the one at launch, and the bar opened
    // again for the display.
    func testAfterTheHideAtLaunchIsStoppedTheUsersHideStays() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        let stops: [(name: String, holdsAtLaunch: Bool, stop: () throws -> Void)] = [
            ("option", false, { Preferences.expandWhenExternalDisplayConnected = true }),
            ("display", true, { self.externalDisplays = [2, 3]; self.displaysChange() }),
            ("shortcut", true, {
                self.isMouseInMenuBar = true
                try command(.command)
                self.controller.toggleFromShortcut()
                try command([])
                self.isMouseInMenuBar = false
            }),
        ]
        Preferences.isAutoHide = false
        for (name, holdsAtLaunch, stop) in stops {
            Preferences.expandWhenExternalDisplayConnected = holdsAtLaunch
            externalDisplays = [2]
            engine = FakeEngine()
            engine.isReadingIcons = true
            launch()
            XCTAssertEqual(engine.state, .calibrating, name)
            try stop()
            engine.isReadingIcons = false
            performDelays()
            XCTAssertEqual(engine.state, .expanded, name)
            // The display holds it from here on.
            let collapses = engine.collapses
            Preferences.isAutoHide = true
            autoCollapse?()
            XCTAssertEqual(engine.collapses, collapses, name)
            XCTAssertEqual(engine.state, .expanded, name)
            Preferences.isAutoHide = false
            controller.expandCollapseIfNeeded()
            performDelays()
            XCTAssertEqual(engine.state, .collapsed, name)
        }
    }

    func testAfterTheSeparatorsStopTheHideAtLaunchTheUsersHideStays() {
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        engine.isReadingIcons = true
        launch()
        controller.showHideSeparatorsAndAlwayHideArea()
        XCTAssertEqual(engine.state, .expanded)
        engine.isReadingIcons = false
        // The display holds it from here on.
        controller.handleWindowClick()
        performDelays()
        XCTAssertTrue(hitTests.isEmpty)
        Preferences.collapseWhenLocked = true
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .collapsed)
    }

    // ⌘ let go: a hide of its own follows, unless the user is first.
    func testTheUsersHideRightAfterCommandStoppedTheOneAtLaunchStays() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws {
            controller.handleCommandKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        }
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        engine.isReadingIcons = true
        launch()
        isMouseInMenuBar = true
        try command(.command)
        try command([])
        engine.isReadingIcons = false
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // It couldn't hide anything, so the one that can still opens the bar for the display.
    func testAClickThatCantHideYetLeavesTheDisplaysHoldAtLaunch() {
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        externalDisplays = [2]
        for lacksAccess in [true, false] {
            engine = FakeEngine()
            engine.canCollapse = false
            engine.isArrangementValid = lacksAccess
            isAccessibilityMissing = lacksAccess
            launch(collapsed: false)
            controller.expandCollapseIfNeeded()
            engine.canCollapse = true
            engine.isArrangementValid = true
            isAccessibilityMissing = false
            for _ in 0...21 { performDelays() }
            XCTAssertEqual(engine.state, .expanded, "\(lacksAccess)")
            XCTAssertGreaterThan(engine.collapses, 0, "\(lacksAccess)")
        }
    }

    // An app that just opened made the bar wait to hide, before the hide at launch.
    func testADisplayHoldsABarWaitingToHideBeforeTheHideAtLaunch() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        Preferences.isAutoHide = false
        Preferences.autoCollapseOnFocusChange = true
        appAge = 1
        // The display connects, or the option is turned on.
        for connects in [true, false] {
            Preferences.expandWhenExternalDisplayConnected = connects
            externalDisplays = connects ? [] : [2]
            engine = FakeEngine()
            launch(collapsed: false)
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                       userInfo: [NSWorkspace.applicationUserInfoKey: finder])
            if connects {
                externalDisplays = [2]
                displaysChange()
            } else {
                Preferences.expandWhenExternalDisplayConnected = true
            }
            for _ in 0...21 { performDelays() }
            XCTAssertEqual(engine.state, .expanded, "\(connects)")
            XCTAssertEqual(engine.collapses, 0, "\(connects)")
            controller.expandCollapseIfNeeded()
            XCTAssertEqual(engine.state, .collapsed, "\(connects)")
        }
    }

    // The screen locks before the user hides it.
    func testAfterTheOptionStopsTheHideAtLaunchLockingHidesTheBar() {
        Preferences.isAutoHide = false
        Preferences.collapseWhenLocked = true
        externalDisplays = [2]
        engine.isReadingIcons = true
        launch()
        Preferences.expandWhenExternalDisplayConnected = true
        XCTAssertEqual(engine.state, .expanded)
        engine.isReadingIcons = false
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .collapsed)
    }

    // The hide at launch comes later, and isn't the user's.
    func testADisplayThatConnectsBeforeTheHideAtLaunchHoldsTheBar() {
        Preferences.isAutoHide = false
        Preferences.expandWhenExternalDisplayConnected = true
        launch(collapsed: false)
        externalDisplays = [2]
        displaysChange()
        for _ in 0...21 { performDelays() }
        XCTAssertEqual(engine.collapses, 1)
        XCTAssertEqual(engine.state, .expanded)
    }

    // Auto-collapse waits for the display, so it doesn't try again instead.
    func testAHideThatKeepsFailingIsTriedAgainAndLeavesTheDisplaysHold() {
        for isCutShort in [true, false] {
            for autoCollapse in [true, false] {
                launchWithADisplay(autoCollapse: autoCollapse)
                engine.canCollapse = false
                engine.isReadingIcons = isCutShort
                controller.expandCollapseIfNeeded()
                engine.isReadingIcons = false
                postToWorkspace(isCutShort ? NSWorkspace.didWakeNotification : NSWorkspace.activeSpaceDidChangeNotification)
                let collapses = engine.collapses
                for _ in 0..<CollapseSupervisor.maxFailures + 1 { performDelays() }
                XCTAssertEqual(engine.collapses, collapses + CollapseSupervisor.maxFailures, "\(isCutShort) \(autoCollapse)")
                XCTAssertEqual(engine.state, .expanded)
                engine.canCollapse = true
                externalDisplays = []
                displaysChange()
                performDelays()
                XCTAssertEqual(engine.state, .collapsed, "\(isCutShort) \(autoCollapse)")
            }
        }
    }

    func testAHideThatFailsOnceAfterAFullScreenSpaceSucceedsTheNextTime() {
        for autoCollapse in [true, false] {
            launchWithADisplay(autoCollapse: autoCollapse)
            engine.canCollapse = false
            controller.expandCollapseIfNeeded()
            performDelays()
            postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
            performDelays()
            XCTAssertEqual(engine.state, .expanded)
            engine.canCollapse = true
            performDelays()
            XCTAssertEqual(engine.state, .collapsed, "\(autoCollapse)")
        }
    }

    // It couldn't be hidden, so unplugging the display still does that.
    func testUnpluggingADisplayHidesABarThatCouldntBeHidden() {
        launchWithADisplay()
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        engine.canCollapse = true
        postToWorkspace(NSWorkspace.didWakeNotification)
        externalDisplays = []
        displaysChange()
        performDelays()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testLeavingAFullScreenSpaceRetriesACollapseThatFailedThere() {
        launch(collapsed: false)
        delays = []
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)

        engine.canCollapse = true
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        delays.last { $0.delay == CollapseSupervisor.settleDelay }?.work.perform()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // With Auto-collapse off nothing else would hide it again.
    func testAHideThatFailsAfterAWakeIsRetried() {
        Preferences.isAutoHide = false
        launch()
        engine.canCollapse = false
        postToWorkspace(NSWorkspace.didWakeNotification)
        let retry = delays.removeLast()
        retry.work.perform()
        XCTAssertEqual(engine.state, .expanded)
        engine.canCollapse = true
        XCTAssertEqual(delays.last?.delay, CollapseSupervisor.settleDelay)
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testWithAutoCollapseItsTimerRetriesAHideThatFailsAfterAWake() throws {
        Preferences.isAutoHide = true
        launch()
        engine.canCollapse = false
        postToWorkspace(NSWorkspace.didWakeNotification)
        for _ in 0..<3 { performDelays() }
        XCTAssertEqual(engine.collapses, 1, "not twice")
        engine.canCollapse = true
        try XCTUnwrap(autoCollapse)()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testSwitchingSpacesLeavesABarTheUserOpened() {
        launch()
        controller.expandCollapseIfNeeded()
        delays = []
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        XCTAssertTrue(delays.isEmpty)
    }

    // MARK: Sections

    // An open bar keeps the always-hidden icons away with separators hidden,
    // and an app opening must not let them out.
    func testAnOpenBarKeepsTheAlwaysHiddenSectionHiddenAfterAWake() {
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        launch()
        controller.expandCollapseIfNeeded()
        engine.alwaysHidden = nil
        postToWorkspace(NSWorkspace.didWakeNotification)
        XCTAssertNil(engine.alwaysHidden, "an app that just opened has no icon to read yet")
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.alwaysHidden?.enabled, true)
        XCTAssertEqual(engine.alwaysHidden?.separatorHidden, true)
    }

    // It would vanish while being ⌘-dragged or about to be clicked.
    func testTheAlwaysHiddenSectionWaitsForThePointerToLeave() {
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        launch()
        controller.expandCollapseIfNeeded()
        postToWorkspace(NSWorkspace.didWakeNotification)
        engine.alwaysHidden = nil
        isMouseInMenuBar = true
        fireLastDelay()
        XCTAssertNil(engine.alwaysHidden)
        isMouseInMenuBar = false
        isMouseButtonDown = true
        fireLastDelay()
        XCTAssertNil(engine.alwaysHidden)
        isMouseButtonDown = false
        XCTAssertEqual(delays.last?.delay, CollapseSupervisor.busyDelay)
        fireLastDelay()
        XCTAssertEqual(engine.alwaysHidden?.separatorHidden, true)
    }

    // Hiding the section again right away cost a read of every icon each time,
    // and one read before the new app's icon was there kept it hidden.
    func testABurstOfChangesWhileHiddenReadsTheIconsOnce() {
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        launch()
        engine.alwaysHidden = nil
        for _ in 0..<5 {
            postToWorkspace(NSWorkspace.didWakeNotification)
            displaysChange()
        }
        XCTAssertNil(engine.alwaysHidden)
        delays.forEach { $0.work.perform() }
        XCTAssertEqual(engine.collapses, 1)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertNil(engine.alwaysHidden, "the collapse covers it")
    }

    // The separator engine keeps its section by itself, so a change in an open
    // bar must not widen it.
    func testTheSeparatorEnginesSectionIsLeftAloneInAnOpenBar() {
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        let engine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: engine))
        for _ in 0...20 where engine.state == .expanded { fireLastDelay() }
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)
        delays = []
        engine.sectionUpdates = 0
        postToWorkspace(NSWorkspace.didWakeNotification)
        displaysChange()
        delays.forEach { $0.work.perform() }
        XCTAssertEqual(engine.sectionUpdates, 0)
    }

    // It fails only once hiding was given up on, which no Space change mends.
    func testSwitchingSpacesDoesNotRetryTheSeparatorEngine() {
        let engine = SeparatorEngine()
        engine.canCollapse = false
        controller = StatusBarController(environment: environment(engine: engine))
        for _ in 0...20 where engine.collapses == 0 { fireLastDelay() }
        delays = []
        postToWorkspace(NSWorkspace.activeSpaceDidChangeNotification)
        XCTAssertTrue(delays.isEmpty)
    }

    func testMenuBarItemsKeepsTheAlwaysHiddenSectionShown() {
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        launch()
        controller.prepareForItemManagement { _ in }
        postToWorkspace(NSWorkspace.didWakeNotification)
        delays.forEach { $0.work.perform() }
        XCTAssertEqual(engine.alwaysHidden?.separatorHidden, false)
        controller.endItemManagement()
        XCTAssertEqual(engine.alwaysHidden?.separatorHidden, true)
    }

    func testTurningTheAlwaysHiddenSectionOffAndOnTellsTheEngine() {
        launch()
        Preferences.alwaysHiddenSectionEnabled = true
        XCTAssertEqual(engine.alwaysHidden?.enabled, true)
        XCTAssertNotNil(controller.alwaysHiddenItem)
        Preferences.alwaysHiddenSectionEnabled = false
        XCTAssertEqual(engine.alwaysHidden?.enabled, false)
        XCTAssertNil(controller.alwaysHiddenItem)
    }

    // MARK: Changed icons

    // Each poll asks every hidden app, so there are none while nothing is hidden.
    func testIconsAreWatchedOnlyWhileHidden() {
        Preferences.store.set(true, forKey: UserDefaults.Key.revealIconsOnActivity)
        engine = RevealingEngine()
        launch()
        XCTAssertTrue(controller.isWatchingActivity)
        controller.togglePresentationMode()
        XCTAssertFalse(controller.isWatchingActivity)
        controller.togglePresentationMode()
        XCTAssertTrue(controller.isWatchingActivity)
        controller.expandCollapseIfNeeded()
        XCTAssertFalse(controller.isWatchingActivity)
    }

    func testWaitingForAnUpdateDoesNotPoll() {
        Preferences.store.set(true, forKey: UserDefaults.Key.revealUpdatedApps)
        engine = RevealingEngine()
        launch()
        XCTAssertFalse(controller.isWatchingActivity)
    }

    // Opening the app opens the bar, which used to end the reveal at once.
    func testAnUpdatedAppShowsOnceTheBarIsHiddenAgain() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        Preferences.store.set(true, forKey: UserDefaults.Key.revealUpdatedApps)
        let engine = RevealingEngine()
        self.engine = engine
        launch()
        Preferences.store.set(["com.apple.finder": "an older one"], forKey: "knownAppVersions")
        controller.runningApplicationsChanged(launched: [finder])
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.revealed, [])
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(engine.revealed, ["com.apple.finder"])
        XCTAssertTrue(controller.isWatchingActivity, "to end it on time")

        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.revealed, [])
        XCTAssertFalse(controller.isWatchingActivity)
    }

    // Its few seconds passed unseen.
    func testAnUpdatedAppShowsAfterPresentationMode() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        Preferences.store.set(true, forKey: UserDefaults.Key.revealUpdatedApps)
        let engine = RevealingEngine()
        self.engine = engine
        launch()
        Preferences.store.set(["com.apple.finder": "an older one"], forKey: "knownAppVersions")
        controller.runningApplicationsChanged(launched: [finder])
        controller.togglePresentationMode()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(engine.reveals, 0, "its time doesn't start yet")
        controller.togglePresentationMode()
        XCTAssertEqual(engine.revealed, ["com.apple.finder"])
        XCTAssertTrue(controller.isWatchingActivity)
    }

    func testAnAppUpdatedDuringPresentationModeShowsAfterIt() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        Preferences.store.set(true, forKey: UserDefaults.Key.revealUpdatedApps)
        let engine = RevealingEngine()
        self.engine = engine
        launch()
        controller.togglePresentationMode()
        Preferences.store.set(["com.apple.finder": "an older one"], forKey: "knownAppVersions")
        controller.runningApplicationsChanged(launched: [finder])
        fireLastDelay()
        XCTAssertEqual(engine.revealed, [])
        controller.togglePresentationMode()
        XCTAssertEqual(engine.revealed, ["com.apple.finder"])
    }

    func testMayOwnNewMenuBarIconFiltersHelpersAndSystemOwners() {
        let appURL = URL(fileURLWithPath: "/Applications/Example.app")
        let helperURL = URL(fileURLWithPath: "/Applications/Example.app/Contents/XPCServices/Helper.xpc")
        XCTAssertTrue(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .regular, bundleIdentifier: "com.example.app", bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertTrue(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .accessory, bundleIdentifier: "com.apple.MenuBarAgent", bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertFalse(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .prohibited, bundleIdentifier: "com.example.app", bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertFalse(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .regular, isTerminated: true, bundleIdentifier: "com.example.app", bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertFalse(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .accessory, bundleIdentifier: "com.example.helper", bundleURL: helperURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertFalse(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .regular, bundleIdentifier: nil, bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertFalse(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .accessory, bundleIdentifier: "com.brunoalumn.tuckaway", bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
        XCTAssertFalse(StatusBarController.mayOwnNewMenuBarIcon(
            .init(activationPolicy: .accessory, bundleIdentifier: "com.apple.controlcenter", bundleURL: appURL),
            ownBundleIdentifier: "com.brunoalumn.tuckaway"))
    }

    func testLaunchingAnAlreadyClassifiedAppDoesNotOpenTheBarOrMissUpdates() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        Preferences.store.set(true, forKey: UserDefaults.Key.revealUpdatedApps)
        let engine = RevealingEngine()
        engine.cachedSections = ["com.apple.finder"]
        self.engine = engine
        launch()
        let invalidationsBefore = engine.invalidations
        Preferences.store.set(["com.apple.finder": "an older one"], forKey: "knownAppVersions")
        controller.runningApplicationsChanged(launched: [finder])
        XCTAssertEqual(engine.state, .collapsed, "already classified app must not flash the bar open")
        XCTAssertEqual(engine.invalidations, invalidationsBefore)
        XCTAssertEqual(engine.revealed, ["com.apple.finder"], "an updated cached app still reveals")
        XCTAssertTrue(controller.isWatchingActivity)
    }

    func testLaunchingAnAppOnSeparatorEngineKeepsSeparateBarOpen() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        let separatorEngine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: separatorEngine))
        for _ in 0...20 where separatorEngine.collapses == 0 { fireLastDelay() }
        XCTAssertEqual(separatorEngine.state, .collapsed)
        separateBar.isShown = true
        controller.runningApplicationsChanged(launched: [finder])
        XCTAssertTrue(separateBar.isShown, "legacy engine does not close the separate bar on app launch")
    }

    // MARK: Sleep and lock

    func testTheDisplaySleepingClosesAnOpenBar() {
        Preferences.collapseWhenLocked = true
        launch()
        controller.expandCollapseIfNeeded()
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testTheDisplaySleepingLeavesItOpenWithTheOptionOff() {
        launch()
        controller.expandCollapseIfNeeded()
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .expanded)
    }

    // MARK: Auto-collapse

    func testAutoCollapseWaitsWhileThePointerIsInTheMenuBar() {
        launch()
        controller.expandCollapseIfNeeded()
        isMouseInMenuBar = true
        autoCollapse?()
        XCTAssertEqual(engine.state, .expanded)
        isMouseInMenuBar = false
        autoCollapse?()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testAFailingCollapseIsRetriedThreeTimes() {
        launch(collapsed: false)
        engine.canCollapse = false
        controller.expandCollapseIfNeeded()
        for _ in 0..<10 {
            let fire = autoCollapse
            autoCollapse = nil
            fire?()
        }
        XCTAssertEqual(engine.collapses, 1 + CollapseSupervisor.maxFailures)
    }

    // An imported settings file can hold anything.
    func testANonsenseDelayFallsBackToTheDefault() {
        for value in [0, -5, Double.nan] {
            Preferences.numberOfSecondForAutoHide = value
            XCTAssertEqual(Preferences.numberOfSecondForAutoHide, 10)
        }
        Preferences.numberOfSecondForAutoHide = 1e9
        XCTAssertEqual(Preferences.numberOfSecondForAutoHide, 3600)
        Preferences.numberOfSecondForAutoHide = 30
        XCTAssertEqual(Preferences.numberOfSecondForAutoHide, 30)
    }

    // MARK: Presentation mode

    func testEndingPresentationModeHidesABarThatWasHidden() {
        launch()
        controller.togglePresentationMode()
        XCTAssertTrue(engine.isPresenting)
        engine.opensAfterPresenting = true
        controller.togglePresentationMode()
        XCTAssertEqual(engine.state, .expanded)
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testMenuBarItemsEndsPresentationModeAndKeepsItOff() {
        launch()
        controller.togglePresentationMode()
        controller.prepareForItemManagement { _ in }
        XCTAssertFalse(engine.isPresenting)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(beeps, 0)
        controller.togglePresentationMode()
        XCTAssertFalse(engine.isPresenting)
        XCTAssertEqual(beeps, 1, "the user may be about to share the screen")
    }

    // The bar may have changed meanwhile, and only then is it read again.
    func testEndingPresentationModeInAnOpenBarHidesTheAlwaysHiddenSection() {
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        launch()
        controller.expandCollapseIfNeeded()
        controller.togglePresentationMode()
        postToWorkspace(NSWorkspace.didWakeNotification)
        delays.forEach { $0.work.perform() }
        delays = []
        engine.alwaysHidden = nil
        controller.togglePresentationMode()
        XCTAssertNil(engine.alwaysHidden)
        XCTAssertEqual(delays.last?.delay, CollapseSupervisor.settleDelay)
        fireLastDelay()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.alwaysHidden?.separatorHidden, true)
    }

    func testMenuBarItemsEndsPresentationModeStillWaitingToStart() {
        launch()
        engine.startsPresentingOnExpand = true
        controller.prepareForItemManagement { _ in }
        XCTAssertFalse(engine.isPresenting)
    }

    // MARK: VoiceOver

    func testTheArrowOffersTheMenusEntriesToVoiceOver() {
        launch()
        let names = controller.toggleItem.button?.accessibilityCustomActions()?.map(\.name) ?? []
        XCTAssertTrue(names.contains("Settings…".localized))
        XCTAssertTrue(names.contains("Quit Tuckaway".localized))
    }

    func testTheWholeMenuCanBeOpenedWithVoiceOver() {
        launch()
        let names = controller.toggleItem.button?.accessibilityCustomActions()?.map(\.name) ?? []
        XCTAssertEqual(names.first, "Show Menu".localized)
    }

    private func press(_ type: NSEvent.EventType?, at timestamp: TimeInterval = 100, flags: NSEvent.ModifierFlags = []) throws {
        currentEvent = type.flatMap {
            $0 == .keyDown
                ? NSEvent.keyEvent(with: $0, location: .zero, modifierFlags: [], timestamp: timestamp, windowNumber: 0, context: nil,
                                   characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
                : NSEvent.mouseEvent(with: $0, location: .zero, modifierFlags: [], timestamp: timestamp, windowNumber: 0, context: nil,
                                     eventNumber: 0, clickCount: 1, pressure: 0)
        }
        liveFlags = flags
        controller.btnExpandCollapsePressed(sender: try XCTUnwrap(controller.toggleItem.button))
    }

    // Its keys are Control and Option, and the event in hand is an old one.
    func testAVoiceOverPressOnlyShowsOrHides() throws {
        launch()
        let separatorsHidden = Preferences.areSeparatorsHidden
        try press(.keyDown, flags: [.control, .option])
        XCTAssertEqual(engine.state, .expanded)
        try press(.leftMouseUp, at: 40, flags: [.control, .option])
        XCTAssertEqual(engine.state, .collapsed)
        try press(.leftMouseUp)
        XCTAssertEqual(engine.state, .expanded)
        try press(.leftMouseUp, flags: [.control, .option])
        XCTAssertEqual(engine.state, .collapsed, "the event of the click before")
        XCTAssertEqual(Preferences.areSeparatorsHidden, separatorsHidden)
    }

    func testAVoiceOverPressJustAfterAClickInSettingsOnlyShowsOrHides() throws {
        launch()
        let separatorsHidden = Preferences.areSeparatorsHidden
        func press(after style: NSWindow.StyleMask) throws {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: style, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 99.5,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            XCTAssertTrue(event.window === window)
            currentEvent = event
            liveFlags = [.control, .option]
            controller.btnExpandCollapsePressed(sender: try XCTUnwrap(controller.toggleItem.button))
        }
        try press(after: .titled)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(Preferences.areSeparatorsHidden, separatorsHidden)
        // The menu bar's own window has no title bar.
        try press(after: .borderless)
        XCTAssertNotEqual(Preferences.areSeparatorsHidden, separatorsHidden)
    }

    func testAnOptionClickStillTogglesTheSeparators() throws {
        launch()
        let separatorsHidden = Preferences.areSeparatorsHidden
        try press(.leftMouseUp, flags: .option)
        XCTAssertNotEqual(Preferences.areSeparatorsHidden, separatorsHidden)
    }

    func testShortcutsSayWhatTheyChanged() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        launch()
        controller.togglePresentationModeFromShortcut()
        controller.togglePresentationModeFromShortcut()
        XCTAssertEqual(said, ["Presentation mode is on".localized, "Presentation mode is off".localized])
        said = []
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        var profiles = MenuBarProfiles()
        profiles.save("Work", apps: ["a"])
        profiles.active = nil
        store.profiles = profiles
        controller.toggleProfileFromShortcut(named: "Work")
        controller.toggleProfileFromShortcut(named: "Work")
        controller.toggleProfileFromShortcut(named: "Gone")
        XCTAssertEqual(said, [String(format: "Profile: %@".localized, "Work"),
                              String(format: "Profile: %@".localized, "Use the Arrow".localized)])
    }

    func testTheShowHideShortcutSaysWhatItChanged() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let shown = "Icons are shown".localized, hidden = "Icons are hidden".localized
        launch()
        func press() -> [String] {
            said = []
            controller.toggleFromShortcut()
            return said
        }
        XCTAssertEqual(press(), [shown])
        engine.canCollapse = false
        XCTAssertEqual(press(), [], "it couldn't hide them")
        engine.canCollapse = true
        controller.toggleItem.button.map(controller.btnExpandCollapsePressed)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(said, [], "hidden later by something else")
        XCTAssertEqual(press(), [shown])
        XCTAssertEqual(press(), [hidden])
        separateBar.isShown = true
        XCTAssertEqual(press(), [hidden])
        XCTAssertFalse(separateBar.isShown)
        controller.togglePresentationMode()
        XCTAssertEqual(press(), ["Presentation mode is off".localized])
        // The arrow, or hiding on time, isn't the shortcut.
        said = []
        controller.expandCollapseIfNeeded()
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(said, [])
    }

    // The separators' menu item opens the bar the shortcut was still hiding.
    func testAHideCutShortByTheSeparatorsIsntAnnouncedLater() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        for separatorsHidden in [false, true] {
            engine = FakeEngine()
            Preferences.areSeparatorsHidden = separatorsHidden
            launch()
            controller.expandCollapseIfNeeded()
            engine.isReadingIcons = true
            controller.toggleFromShortcut()
            XCTAssertEqual(engine.state, .calibrating)
            controller.showHideSeparatorsAndAlwayHideArea()
            XCTAssertEqual(engine.state, .expanded)
            engine.isReadingIcons = false
            controller.expandCollapseIfNeeded()
            XCTAssertEqual(engine.state, .collapsed)
            XCTAssertEqual(said, [], "the arrow hid them")
            controller.expandCollapseIfNeeded()
            controller.toggleFromShortcut()
            XCTAssertEqual(said, ["Icons are hidden".localized], "and the shortcut still says so")
            said = []
        }
    }

    // macOS 13–26, with the separator dragged past the arrow.
    func testABarThatCantHideBeepsAndIsntAnnouncedLater() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        Preferences.isAutoHide = true
        let engine = SeparatorEngine()
        engine.isArrangementValid = false
        controller = StatusBarController(environment: environment(engine: engine))
        beeps = 0
        controller.toggleFromShortcut()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(beeps, 1)
        autoCollapse?()
        XCTAssertEqual(beeps, 1, "only when asked")
        engine.isArrangementValid = true
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(said, [], "the arrow hid them")
        controller.toggleFromShortcut()
        controller.toggleFromShortcut()
        XCTAssertEqual(said, ["Icons are shown".localized, "Icons are hidden".localized])
        XCTAssertEqual(beeps, 1)
    }

    func testSeparatorsThatCantHideBeep() {
        Preferences.store.set(true, forKey: UserDefaults.Key.alwaysHiddenSectionEnabled)
        Preferences.areSeparatorsHidden = false
        launch()
        engine.isAlwaysHiddenSeparatorPlaced = false
        beeps = 0
        controller.showHideSeparatorsAndAlwayHideArea()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(beeps, 0, "the bar opened")
        controller.showHideSeparatorsAndAlwayHideArea()
        XCTAssertFalse(Preferences.areSeparatorsHidden)
        XCTAssertEqual(beeps, 1)
        engine.isAlwaysHiddenSeparatorPlaced = true
        controller.showHideSeparatorsAndAlwayHideArea()
        XCTAssertTrue(Preferences.areSeparatorsHidden)
        controller.showHideSeparatorsAndAlwayHideArea()
        XCTAssertFalse(Preferences.areSeparatorsHidden)
        XCTAssertEqual(beeps, 1)
    }

    // Both showed only as a button without a name.
    func testTheSeparatorsHaveNames() {
        Preferences.store.set(true, forKey: UserDefaults.Key.alwaysHiddenSectionEnabled)
        launch()
        XCTAssertEqual(controller.separatorItem.button?.accessibilityLabel(), "Separator".localized)
        XCTAssertEqual(controller.alwaysHiddenItem?.button?.accessibilityLabel(), "Always-hidden separator".localized)
    }

    func testFindHiddenIconBeepsInPresentationMode() throws {
        try XCTSkipUnless(StatusBarController.supportsHiddenIconSearch)
        launch()
        controller.showHiddenIconSearch()
        XCTAssertEqual(beeps, 0)
        controller.togglePresentationMode()
        controller.showHiddenIconSearch()
        XCTAssertEqual(beeps, 1)
    }

    func testFindHiddenIconSaysWhichIconIsSelected() throws {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let search = HiddenIconSearchController()
        search.present = { _ in }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let entries = ["Alpha", "Beta"].map { HiddenIconSearchController.Entry(name: $0, icon: nil, frame: .zero) }
        search.show(entries: entries, below: .zero, on: screen) { _ in }
        XCTAssertEqual(said, ["Alpha"])
        _ = search.control(NSControl(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        XCTAssertEqual(said, ["Alpha", "Beta"])
        search.show(entries: [], below: .zero, on: screen) { _ in }
        XCTAssertEqual(said.last, "No hidden icons".localized)
    }

    // Only the first eight could be reached.
    func testFindHiddenIconReachesEveryMatch() throws {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let search = HiddenIconSearchController()
        search.present = { _ in }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let entries = (1...10).map { HiddenIconSearchController.Entry(name: "Icon \($0)", icon: nil, frame: .zero) }
        var opened: String?
        search.show(entries: entries, below: .zero, on: screen) { opened = $0.name }
        for _ in 0..<12 {
            _ = search.control(NSControl(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        }
        XCTAssertEqual(said.last, "Icon 10")
        XCTAssertEqual(search.rowTitles, (3...10).map { "Icon \($0)" })
        for _ in 0..<8 {
            _ = search.control(NSControl(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveUp(_:)))
        }
        XCTAssertEqual(search.rowTitles, (2...9).map { "Icon \($0)" })
        _ = search.control(NSControl(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(opened, "Icon 2")
    }

    // Tab moves the keyboard to a row, where the search field no longer sees Esc.
    func testEscClosesFindHiddenIconFromARow() throws {
        let search = HiddenIconSearchController()
        var panel: NSPanel?
        search.present = { panel = $0 }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        var opened = false
        search.show(entries: [.init(name: "A", icon: nil, frame: .zero)], below: .zero, on: screen) { _ in opened = true }
        try XCTUnwrap(panel).cancelOperation(nil)
        _ = search.control(NSControl(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertFalse(opened, "closed, so there is nothing to open")
    }

    func testTheSeparateBarOffersItsRightClickMenuToVoiceOver() throws {
        let view = HiddenItemsBarView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        XCTAssertEqual((view.accessibilityChildren()?.first as? NSAccessibilityElement)?.accessibilityRole(), .staticText, "says it's empty")

        let icon = HiddenItemsBarItem(image: NSImage(size: NSSize(width: 20, height: 20)), sourceRect: .zero, windowNumber: 0, name: "A")
        view.configure(items: [icon]) { _ in }
        var kept = false
        let target = MenuTarget { kept = true }
        view.menuProvider = { _ in
            let menu = NSMenu()
            menu.addItem(withTitle: "Keep Visible", action: #selector(MenuTarget.pick), keyEquivalent: "").target = target
            menu.addItem(.separator())
            return menu
        }
        let element = try XCTUnwrap(view.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertEqual(element.accessibilityRole(), .button)
        let actions = try XCTUnwrap(element.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Keep Visible"])
        XCTAssertEqual(actions.first?.handler?(), true)
        XCTAssertTrue(kept)
    }

    // MARK: Separate bar

    // It opened the icon instead of its menu.
    func testAControlClickInTheSeparateBarIsARightClick() throws {
        let view = HiddenItemsBarView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        var clicks = 0, menus = 0
        view.popUp = { _, _, _ in menus += 1 }
        view.configure(items: [HiddenItemsBarItem(image: NSImage(size: NSSize(width: 20, height: 20)), sourceRect: .zero, windowNumber: 0)]) { _ in clicks += 1 }
        let icon = try XCTUnwrap(view.layoutItemRects().first)
        func click(_ flags: NSEvent.ModifierFlags = [], at point: CGPoint? = nil) throws {
            view.mouseUp(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point ?? CGPoint(x: icon.midX, y: icon.midY), modifierFlags: flags,
                                                                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)))
        }
        try click(.control)
        XCTAssertEqual([clicks, menus], [1, 0], "there is no menu")
        view.menuProvider = { _ in NSMenu() }
        try click(.control)
        XCTAssertEqual([clicks, menus], [1, 1])
        try click(.control, at: .zero)
        XCTAssertEqual([clicks, menus], [1, 1], "beside the icon")
        try click()
        XCTAssertEqual([clicks, menus], [2, 1])
        view.menuProvider = { _ in nil }
        try click(.control)
        XCTAssertEqual([clicks, menus], [2, 1], "as a right-click there")
    }

    func testControlCountsFromThePressInTheSeparateBar() throws {
        let view = HiddenItemsBarView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        var clicks = 0, menus = 0
        view.popUp = { _, _, _ in menus += 1 }
        view.menuProvider = { _ in NSMenu() }
        func show() {
            view.configure(items: [HiddenItemsBarItem(image: NSImage(size: NSSize(width: 20, height: 20)), sourceRect: .zero, windowNumber: 0)]) { _ in clicks += 1 }
        }
        show()
        let icon = try XCTUnwrap(view.layoutItemRects().first)
        func send(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: icon.midX, y: icon.midY), modifierFlags: flags,
                                                         timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
        }
        try send(.leftMouseDown, .control)
        try send(.leftMouseUp)
        XCTAssertEqual([clicks, menus], [0, 1], "Control was let go of first")
        try send(.leftMouseDown)
        try send(.leftMouseUp)
        XCTAssertEqual([clicks, menus], [1, 1], "an ordinary click after it")
        // Not for a release whose press went elsewhere, or for other icons.
        try send(.leftMouseDown, .control)
        try send(.leftMouseUp)
        try send(.leftMouseUp)
        XCTAssertEqual([clicks, menus], [2, 2])
        try send(.leftMouseDown, .control)
        show()
        try send(.leftMouseUp)
        XCTAssertEqual([clicks, menus], [3, 2])
    }

    // Its clicks go to where the icons were.
    func testAChangeToTheMenuBarClosesTheSeparateBar() {
        launch()
        separateBar.isShown = true
        postToWorkspace(NSWorkspace.didWakeNotification)
        XCTAssertFalse(separateBar.isShown)
    }

    func testADisplayChangeClosesTheSeparatorEnginesBar() {
        let engine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: engine))
        engine.state = .collapsed
        separateBar.isShown = true
        // As opening it leaves the arrow.
        controller.toggleItem.button?.image = Assets.collapseImage
        displaysChange()
        XCTAssertFalse(separateBar.isShown)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(controller.toggleItem.button?.image?.tiffRepresentation, Assets.expandImage?.tiffRepresentation)
        XCTAssertNotEqual(Assets.expandImage?.tiffRepresentation, Assets.collapseImage?.tiffRepresentation)
    }

    func testTuckawaysOwnItemsArentIconsOfTheSeparateBar() {
        launch()
        func isOwn(_ title: String?) -> Bool {
            controller.isHiddenBarStatusWindow(title.map { [kCGWindowName as String: $0] } ?? [:], appBundleIdentifier: "app.own")
        }
        for title in ["app.own", "hiddenbar_separate", MenuBarSpacers.autosaveName(0)] { XCTAssertTrue(isOwn(title), title) }
        for title in ["Item-0", "", nil] { XCTAssertFalse(isOwn(title)) }
    }

    func testABarOpenedBecauseTheSeparateOneCouldntBeHidesOnTime() throws {
        Preferences.isAutoHide = true
        Preferences.showHiddenItemsInSeparateBar = true
        let engine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: engine))
        engine.state = .collapsed
        autoCollapse = nil
        controller.restoreInlineMenuBarAfterInvalidSeparatePosition()
        XCTAssertEqual(engine.state, .expanded)
        try XCTUnwrap(autoCollapse)()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // Before macOS 27 the menu bar opens and hides again while the row is made,
    // which took three steps. `steps` of them have run when this returns.
    private func openSeparatorEnginesBar(steps: Int) throws -> SeparatorEngine {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        Preferences.isAutoHide = false
        Preferences.showHiddenItemsInSeparateBar = true
        canCaptureScreen = true
        separateBar.isShown = false
        let engine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: engine))
        engine.state = .collapsed
        delays = []
        try pressArrow()
        XCTAssertTrue(captureShield.isShown)
        for _ in 0..<steps { fireOpeningStep() }
        return engine
    }

    private func pressArrow() throws {
        controller.btnExpandCollapsePressed(sender: try XCTUnwrap(controller.toggleItem.button))
    }

    // Each only once, as the real delays do.
    private func fireOpeningStep() {
        let due = delays.filter { $0.delay <= 0.2 }
        delays.removeAll { $0.delay <= 0.2 }
        for (_, work) in due where !work.isCancelled { work.perform() }
    }

    private func fireOpeningSteps() {
        for _ in 0..<5 { fireOpeningStep() }
    }

    func testTheSeparatorEnginesBarOpens() throws {
        let engine = try openSeparatorEnginesBar(steps: 1)
        XCTAssertEqual(engine.state, .expanded, "for the picture")
        fireOpeningSteps()
        XCTAssertTrue(separateBar.isShown)
        XCTAssertFalse(captureShield.isShown)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Hide icons".localized)
        try pressArrow()
        XCTAssertFalse(separateBar.isShown)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Show hidden icons".localized)
        XCTAssertEqual(engine.state, .collapsed)
        try pressArrow()
        fireOpeningSteps()
        // As turning the option off does.
        separateBar.hide()
        try pressArrow()
        fireOpeningSteps()
        XCTAssertTrue(separateBar.isShown, "it was no longer opening")
    }

    private func picture(of strip: CGRect) -> CGImage? {
        CGContext(data: nil, width: Int(strip.width), height: Int(strip.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }

    // On macOS 27 the row takes two pictures, with the hidden icons shown in between.
    private func openNativeBar() throws -> PeekingEngine {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        Preferences.isAutoHide = false
        Preferences.showHiddenItemsInSeparateBar = true
        canCaptureScreen = true
        separateBar.isShown = false
        captures = []
        let screen = try XCTUnwrap(NSScreen.screens.first).frame
        arrowFrame = CGRect(x: screen.midX, y: screen.maxY - 24, width: 20, height: 24)
        let engine = PeekingEngine()
        engine.canPeek = true
        engine.hiddenItems = [MenuBarInventoryItem(bundleIdentifier: "a", frame: CGRect(x: screen.midX - 100, y: 0, width: 20, height: 24))]
        controller = StatusBarController(environment: environment(engine: engine))
        // Hidden as at launch, so the app knows it was.
        for _ in 0...20 where engine.collapses == 0 { fireLastDelay() }
        XCTAssertEqual(engine.state, .collapsed)
        delays = []
        try pressArrow()
        XCTAssertEqual(captures.map(\.excludesOwnWindows), [false])
        return engine
    }

    private func takePicture() {
        guard !captures.isEmpty else { return }
        captures.removeFirst().take()
    }

    func testTheNativeBarOpens() throws {
        let engine = try openNativeBar()
        takePicture()
        XCTAssertTrue(freeze.isShown)
        fireOpeningStep()
        XCTAssertEqual(captures.map(\.excludesOwnWindows), [true])
        takePicture()
        XCTAssertFalse(separateBar.isShown, "the icons are still going")
        fireOpeningStep()
        XCTAssertTrue(separateBar.isShown)
        XCTAssertFalse(freeze.isShown)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Hide icons".localized)
        try pressArrow()
        XCTAssertFalse(separateBar.isShown)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Show hidden icons".localized)
    }

    func testPresentationModeClosesTheSeparateBarForGood() throws {
        let engine = try openNativeBar()
        takePicture()
        fireOpeningStep()
        takePicture()
        fireOpeningStep()
        XCTAssertTrue(separateBar.isShown)
        controller.togglePresentationMode()
        XCTAssertFalse(separateBar.isShown)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Presentation Mode".localized)
        controller.togglePresentationMode()
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Show hidden icons".localized)
        XCTAssertEqual(controller.toggleItem.button?.image?.tiffRepresentation, Assets.expandImage?.tiffRepresentation)
    }

    // It counted as opening for good, and the next change of display hid the bar.
    func testABarOpenedBecauseTheNativeOneCouldntBeStaysOpen() throws {
        for failsAtPeek in [true, false] {
            let engine = try openNativeBar()
            if failsAtPeek {
                engine.canPeek = false
                engine.opensWhenPeekFails = true
                takePicture()
            } else {
                takePicture()
                fireOpeningStep()
                canPicture = false
                takePicture()
                // The icons couldn't be hidden again either.
                engine.state = .expanded
                fireOpeningStep()
                canPicture = true
            }
            XCTAssertEqual(engine.state, .expanded, "at peek: \(failsAtPeek)")
            XCTAssertFalse(freeze.isShown, "at peek: \(failsAtPeek)")
            XCTAssertFalse(separateBar.isShown, "at peek: \(failsAtPeek)")
            let collapses = engine.collapses
            displaysChange()
            XCTAssertEqual(engine.collapses, collapses, "at peek: \(failsAtPeek)")
            XCTAssertEqual(engine.state, .expanded, "at peek: \(failsAtPeek)")
        }
    }

    // It stayed open for good.
    func testABarOpenedBecauseTheNativeOneCouldntBeHidesByItself() throws {
        let engine = try openNativeBar()
        Preferences.isAutoHide = true
        autoCollapseTimer = nil
        engine.canPeek = false
        engine.opensWhenPeekFails = true
        takePicture()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(autoCollapseTimer?.isValid, true)
    }

    func testNoPictureIsTakenOnceTheHiddenIconsAreGone() throws {
        let engine = try openNativeBar()
        takePicture()
        engine.hiddenItems = []
        fireOpeningStep()
        XCTAssertTrue(captures.isEmpty)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertFalse(freeze.isShown)
    }

    // Until then an arrow press only took back a row that would never come.
    func testAPictureThatNeverComesIsGivenUpOn() throws {
        for steps in 0...2 {
            let engine = try openNativeBar()
            [takePicture, fireOpeningStep].prefix(steps).forEach { $0() }
            try XCTUnwrap(delays.first { $0.delay == 3 }).work.perform()
            XCTAssertFalse(freeze.isShown, "\(steps)")
            while !captures.isEmpty { takePicture() }
            fireOpeningSteps()
            XCTAssertFalse(separateBar.isShown, "too late, \(steps)")
            XCTAssertEqual(engine.state, .collapsed, "\(steps)")
            try pressArrow()
            XCTAssertEqual(captures.map(\.excludesOwnWindows), [false], "the next press tries again, \(steps)")
        }
    }

    // The row came up on the lock screen.
    func testLockingWhileTheNativeBarOpensTakesItBack() throws {
        Preferences.collapseWhenLocked = true
        for steps in 0...3 {
            let engine = try openNativeBar()
            let opening = [takePicture, fireOpeningStep, takePicture, fireOpeningStep]
            opening.prefix(steps).forEach { $0() }
            controller.handleScreenLocked()
            opening.dropFirst(steps).forEach { $0() }
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(freeze.isShown, "\(steps)")
            XCTAssertEqual(engine.state, .collapsed, "\(steps)")
        }
    }

    func testLockingWhileTheSeparatorEnginesBarOpensTakesItBack() throws {
        Preferences.collapseWhenLocked = true
        for steps in 0...2 {
            let engine = try openSeparatorEnginesBar(steps: steps)
            postToWorkspace(NSWorkspace.screensDidSleepNotification)
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .collapsed, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
        }
    }

    // The menu bar opened instead, or the row came anyway.
    func testAClickWhileTheSeparatorEnginesBarOpensTakesItBack() throws {
        for steps in 0...2 {
            let engine = try openSeparatorEnginesBar(steps: steps)
            try pressArrow()
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .collapsed, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
            // And the next one opens it.
            try pressArrow()
            fireOpeningSteps()
            XCTAssertTrue(separateBar.isShown, "\(steps)")
        }
    }

    // The bar hid under the icons being arranged.
    func testMenuBarItemsStaysOpenWhileTheSeparatorEnginesBarOpens() throws {
        for steps in 0...2 {
            let engine = try openSeparatorEnginesBar(steps: steps)
            controller.prepareForItemManagement { _ in }
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .expanded, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
            delays = []
            controller.endItemManagement()
            fireLastDelay()
            XCTAssertEqual(engine.state, .collapsed, "hidden as before: \(steps)")
        }
    }

    func testADisplayChangeWhileTheSeparatorEnginesBarOpensHidesIt() throws {
        for steps in 0...2 {
            let engine = try openSeparatorEnginesBar(steps: steps)
            displaysChange()
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .collapsed, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
        }
    }

    func testAnExternalDisplayOpensTheMenuBarInsteadOfTheRow() throws {
        Preferences.expandWhenExternalDisplayConnected = true
        for steps in 0...2 {
            externalDisplays = []
            let engine = try openSeparatorEnginesBar(steps: steps)
            externalDisplays = [2]
            displaysChange()
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .expanded, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
        }
    }

    // Only for the picture, it counted as open already.
    func testTurningTheExternalDisplayOptionOnWhileTheSeparatorEnginesBarOpens() throws {
        externalDisplays = [2]
        for steps in 0...2 {
            Preferences.expandWhenExternalDisplayConnected = false
            let engine = try openSeparatorEnginesBar(steps: steps)
            Preferences.expandWhenExternalDisplayConnected = true
            controller.updateAutoHide()
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .expanded, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
            Preferences.expandWhenExternalDisplayConnected = false
            controller.updateAutoHide()
            for (_, work) in delays where !work.isCancelled { work.perform() }
            XCTAssertEqual(engine.state, .collapsed, "hidden as before: \(steps)")
        }
    }

    func testAnOptionClickWhileTheSeparatorEnginesBarOpensShowsTheMenuBar() throws {
        for steps in 0...2 {
            for hidden in [false, true] {
                Preferences.areSeparatorsHidden = hidden
                let engine = try openSeparatorEnginesBar(steps: steps)
                controller.showHideSeparatorsAndAlwayHideArea()
                fireOpeningSteps()
                XCTAssertEqual(engine.state, .expanded, "\(steps)")
                XCTAssertFalse(separateBar.isShown, "\(steps)")
                XCTAssertFalse(captureShield.isShown, "\(steps)")
                XCTAssertEqual(Preferences.areSeparatorsHidden, !hidden)
            }
        }
    }

    func testSwitchingAppsOrClickingAWindowTakesTheOpeningSeparatorEnginesBarBack() throws {
        Preferences.autoCollapseOnFocusChange = true
        let other = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
        // An app that just opened, too.
        for age in [0, 100] as [TimeInterval] {
            appAge = age
            for steps in 0...2 {
                let engine = try openSeparatorEnginesBar(steps: steps)
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                           userInfo: [NSWorkspace.applicationUserInfoKey: other as Any])
                fireOpeningSteps()
                XCTAssertEqual(engine.state, .collapsed, "\(steps)")
                XCTAssertFalse(separateBar.isShown, "\(steps)")
                XCTAssertFalse(captureShield.isShown, "\(steps)")
            }
        }
        for steps in 0...2 {
            let engine = try openSeparatorEnginesBar(steps: steps)
            controller.handleWindowClick()
            try XCTUnwrap(delays.last { $0.delay == 0.25 }).work.perform()
            hitTests.last?.answer(AccessibilityHit(app: 7, role: "AXWindow"))
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .collapsed, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
        }
    }

    func testDraggingAnIconWhileTheSeparatorEnginesBarOpens() throws {
        Preferences.areSeparatorsHidden = false
        for steps in 0...2 {
            isMouseInMenuBar = true
            let engine = try openSeparatorEnginesBar(steps: steps)
            controller.handleConfigurationDragEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDragged, location: .zero, modifierFlags: .command, timestamp: 100, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0)))
            fireOpeningSteps()
            XCTAssertEqual(engine.state, .expanded, "\(steps)")
            XCTAssertFalse(separateBar.isShown, "\(steps)")
            XCTAssertFalse(captureShield.isShown, "\(steps)")
        }
    }

    // The bar hid under the second icon.
    func testDraggingAnotherIconRightAwayKeepsTheBarOpen() throws {
        Preferences.areSeparatorsHidden = false
        Preferences.showHiddenItemsInSeparateBar = true
        let engine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: engine))
        engine.state = .collapsed
        isMouseInMenuBar = true
        delays = []
        func send(_ type: NSEvent.EventType) throws {
            controller.handleConfigurationDragEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: .command, timestamp: 100, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0)))
        }
        try send(.leftMouseDragged)
        try send(.leftMouseUp)
        XCTAssertEqual(engine.state, .expanded)
        let first = try XCTUnwrap(delays.last).work
        try send(.leftMouseDragged)
        first.perform()
        XCTAssertEqual(engine.state, .expanded)
        try send(.leftMouseUp)
        try XCTUnwrap(delays.last).work.perform()
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testAutoCollapseWaitsWhileThePointerIsInTheSeparateBar() throws {
        Preferences.isAutoHide = true
        launch()
        controller.expandCollapseIfNeeded()
        separateBar.isShown = true
        mouseLocation = CGPoint(x: 150, y: 110)
        try XCTUnwrap(autoCollapse)()
        XCTAssertTrue(separateBar.isShown)
        mouseLocation = CGPoint(x: 150, y: 400)
        try XCTUnwrap(autoCollapse)()
        XCTAssertFalse(separateBar.isShown)
    }

    // The bar counts as hidden then, so the row stayed.
    func testSwitchingAppsOrClickingAWindowClosesTheSeparateBar() {
        Preferences.autoCollapseOnFocusChange = true
        launch()
        let other = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
        func activate() {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                       userInfo: [NSWorkspace.applicationUserInfoKey: other as Any])
        }
        separateBar.isShown = true
        appAge = 0
        mouseLocation = CGPoint(x: 150, y: 110)
        activate()
        controller.handleWindowClick()
        XCTAssertTrue(separateBar.isShown, "the pointer is in it")
        mouseLocation = .zero
        activate()
        XCTAssertFalse(separateBar.isShown)

        separateBar.isShown = true
        controller.handleWindowClick()
        fireLastDelay()
        hitTests.last?.answer(AccessibilityHit(app: 7, role: "AXWindow"))
        XCTAssertFalse(separateBar.isShown)
    }

    // The pick took over from a row still being made, whose picture stayed.
    func testAPickTakesAwayThePictureOverTheBar() {
        let engine = PeekingEngine()
        engine.canPeek = true
        self.engine = engine
        canClickIcons = true
        launch()
        freeze.isShown = true
        controller.openHiddenIcon(at: .zero, listed: [])
        XCTAssertFalse(freeze.isShown)
    }

    // It stayed open for good.
    func testABarOpenedBecauseAPickedIconCouldntShowHidesByItself() {
        let engine = PeekingEngine()
        engine.opensWhenPeekFails = true
        self.engine = engine
        canClickIcons = true
        launch()
        Preferences.isAutoHide = true
        autoCollapseTimer = nil
        controller.openHiddenIcon(at: .zero, listed: [])
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(autoCollapseTimer?.isValid, true)
    }

    // Clicked, and its menu is watched for.
    private func pickAHiddenIcon() -> PeekingEngine {
        let engine = PeekingEngine()
        engine.canPeek = true
        engine.hiddenItems = [MenuBarInventoryItem(bundleIdentifier: "a", frame: CGRect(x: 100, y: 0, width: 20, height: 20))]
        self.engine = engine
        canClickIcons = true
        launch()
        controller.openHiddenIcon(at: engine.hiddenItems[0].frame, listed: engine.hiddenItems)
        fireLastDelay()
        return engine
    }

    // The engine opens the bar when a call ends and the icons can't be read. It hid
    // again 2 s later, with the icon whose menu was open.
    func testAPickedIconsMenuKeepsTheBarOpen() throws {
        Preferences.isAutoHide = true
        Preferences.autoCollapseOnFocusChange = true
        let engine = pickAHiddenIcon()
        XCTAssertEqual(clicks.count, 1)
        let watch = try XCTUnwrap(controller.nativeMenuWatchTimer)
        delays = []
        engine.state = .expanded
        for _ in 0..<3 {
            let pending = delays.filter { !$0.work.isCancelled }
            delays = []
            pending.forEach { $0.work.perform() }
            autoCollapse?()
            XCTAssertFalse(delays.isEmpty, "it's tried again")
        }
        appAge = 100
        let other = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: other as Any])
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(engine.collapses, 0)

        // No menu, or it closed.
        uptime += 2
        watch.fire()
        XCTAssertFalse(watch.isValid)
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
    }

    // The arrow still hides it.
    func testAClickOnTheArrowHidesABarWithAPickedIconsMenuOpen() {
        let engine = pickAHiddenIcon()
        engine.state = .expanded
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertNil(controller.nativeMenuWatchTimer)
    }

    func testClickingAWindowDoesntHideAPickedIconsMenuButLockingDoes() {
        Preferences.collapseWhenLocked = true
        let engine = pickAHiddenIcon()
        engine.state = .expanded
        controller.handleWindowClick()
        // Also what was due before.
        for _ in 0..<3 {
            let due = delays
            delays = []
            for (_, work) in due where !work.isCancelled { work.perform() }
        }
        XCTAssertTrue(hitTests.isEmpty)
        XCTAssertEqual(engine.state, .expanded)
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertNil(controller.nativeMenuWatchTimer)
    }

    func testAnotherPickEndsTheWatchOnTheFirstOnesMenu() throws {
        let engine = pickAHiddenIcon()
        let watch = try XCTUnwrap(controller.nativeMenuWatchTimer)
        controller.openHiddenIcon(at: engine.hiddenItems[0].frame, listed: engine.hiddenItems)
        XCTAssertFalse(watch.isValid)
        fireLastDelay()
        XCTAssertEqual(controller.nativeMenuWatchTimer?.isValid, true)
        XCTAssertEqual(clicks.count, 2)
    }

    func testFindGivesWayToTheSeparateBar() {
        Preferences.showHiddenItemsInSeparateBar = true
        launch()
        iconSearch.isShown = true
        controller.expandCollapseIfNeeded()
        XCTAssertFalse(iconSearch.isShown)
    }

    // Its names stayed on the shared screen, and a pick clicked where its icon had been.
    func testPresentingClosesFind() {
        let engine = PeekingEngine()
        self.engine = engine
        canClickIcons = true
        launch(collapsed: false)
        engine.state = .expanded
        iconSearch.isShown = true
        controller.togglePresentationMode()
        XCTAssertFalse(iconSearch.isShown)
        engine.hiddenItems = [MenuBarInventoryItem(bundleIdentifier: "a", frame: CGRect(x: 100, y: 0, width: 20, height: 20))]
        controller.openHiddenIcon(at: engine.hiddenItems[0].frame, listed: engine.hiddenItems)
        XCTAssertTrue(engine.asked.isEmpty)
        controller.togglePresentationMode()
        engine.whileReading = { [unowned self] in controller.togglePresentationMode() }
        controller.openHiddenIcon(at: engine.hiddenItems[0].frame, listed: engine.hiddenItems)
        XCTAssertEqual(engine.asked.count, 1)
        XCTAssertTrue(clicks.isEmpty, "it started meanwhile")
    }

    // The separator engine hides without it, so the row opened and its clicks did nothing.
    func testAClickInTheSeparateBarWithoutAccessibilityOpensTheMenuBar() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        launch()
        let capture = HiddenItemsBarCapture(items: [], screen: screen, separatorFrame: .zero, menuBarOverlayFrame: .zero,
                                            prefersDarkBackground: false, backgroundImage: nil)
        for _ in 0..<2 {
            engine.state = .collapsed
            separateBar.isShown = true
            controller.activateHiddenItem(atSourceX: 0, from: capture)
            XCTAssertFalse(separateBar.isShown)
            XCTAssertEqual(engine.state, .expanded)
        }
        XCTAssertEqual(accessibilityRequests, 1, "once, not on every click")
    }

    // The list may be older than the last read of the bar.
    func testFindHiddenIconClicksTheIconWhereItIsNow() {
        func item(_ bundle: String, x: CGFloat) -> MenuBarInventoryItem {
            MenuBarInventoryItem(bundleIdentifier: bundle, frame: CGRect(x: x, y: 0, width: 20, height: 20))
        }
        let engine = PeekingEngine()
        self.engine = engine
        canClickIcons = true
        launch(collapsed: false)
        engine.state = .expanded
        let listed = [item("a", x: 100), item("b", x: 130)]
        engine.hiddenItems = [item("a", x: 130), item("b", x: 160)]
        controller.openHiddenIcon(at: listed[1].frame, listed: listed)
        XCTAssertEqual(clicks.map(\.x), [170])
        XCTAssertEqual(engine.asked, [listed], "one of them may show for now")
        engine.hiddenItems = [item("a", x: 130)]
        controller.openHiddenIcon(at: listed[1].frame, listed: listed)
        XCTAssertEqual(clicks.count, 1, "gone, so nothing else is clicked")
        XCTAssertEqual(beeps, 1)
    }

    func testAPickInAHiddenBarAsksAboutTheWholeList() {
        let engine = PeekingEngine()
        engine.canPeek = true
        self.engine = engine
        canClickIcons = true
        launch()
        let listed = [MenuBarInventoryItem(bundleIdentifier: "a", frame: CGRect(x: 100, y: 0, width: 20, height: 20))]
        controller.openHiddenIcon(at: listed[0].frame, listed: listed)
        delays.last?.work.perform()
        XCTAssertEqual(engine.asked, [listed])
        XCTAssertEqual(beeps, 1, "it isn't there any more")
        XCTAssertTrue(clicks.isEmpty)
        engine.hiddenItems = listed
        controller.openHiddenIcon(at: listed[0].frame, listed: listed)
        delays.last?.work.perform()
        XCTAssertEqual(clicks.map(\.x), [110])
        XCTAssertEqual(beeps, 1)
    }

    // MARK: Display changes

    // A change of brightness range opened a hidden bar for two seconds or more.
    func testAScreenNoticeWithTheDisplaysAsTheyWereChangesNothing() {
        launch()
        engine.invalidations = 0
        separateBar.isShown = true
        screenParametersChange()
        XCTAssertEqual(engine.invalidations, 0)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertTrue(separateBar.isShown)
        for change in [{ self.screens[0].frame.size.height = 1000 }, { self.screens[0].notchHeight = 32 }, { self.screens[0].id = 5 },
                       { self.screens.append(.init(id: 2, frame: .zero)) }, { self.externalDisplays = [9] }] {
            engine.invalidations = 0
            change()
            screenParametersChange()
            XCTAssertEqual(engine.invalidations, 1)
            screenParametersChange()
            XCTAssertEqual(engine.invalidations, 1)
        }
    }

    // The arrow may fit on the new one, and auto-collapse stayed off.
    func testAnotherDisplayGivesALostArrowAnotherTry() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        Preferences.isAutoHide = true
        launch()
        arrowFrame = CGRect(x: -50_000, y: -50_000, width: 20, height: 20)
        for _ in 0...MenuBarRescue.maxRepairs {
            engine.state = .collapsed
            controller.rescueArrow()
        }
        XCTAssertTrue(arrowNotice.isShown)
        autoCollapse = nil
        screenParametersChange()
        XCTAssertNil(autoCollapse)
        displaysChange()
        XCTAssertNotNil(autoCollapse)
        XCTAssertFalse(arrowNotice.isShown)
        // Still lost: no more repairs, the notice right away.
        engine.state = .collapsed
        controller.rescueArrow()
        XCTAssertTrue(arrowNotice.isShown)
    }

    // One about to fire judged the arrow by its place on the old display.
    func testADisplayChangeStartsTheAutoCollapseWaitOver() {
        Preferences.isAutoHide = true
        launch()
        controller.expandCollapseIfNeeded()
        autoCollapse = nil
        displaysChange()
        XCTAssertNotNil(autoCollapse)
    }

    // MARK: Saved positions

    func testMisplacedItemsAreMovedAroundTheSeparator() {
        // Larger is further left, so the order is always hidden, separator, arrow.
        let cases: [(isLTR: Bool, saved: [Double?], repaired: [Double?])] = [
            (true, [300, 200, 100], [300, 200, 100]),
            (true, [300, 200, 250], [300, 200, 150]),
            (true, [100, 200, 150], [250, 200, 150]),
            (true, [nil, 200, 300], [nil, 200, 150]),
            (true, [nil, 200, nil], [nil, 200, 150]),
            (true, [300, nil, 100], [nil, nil, 100]),
            (true, [nil, nil, 100], [nil, nil, 100]),
            (true, [nil, nil, nil], [nil, nil, nil]),
            (true, [200, 200, 200], [250, 200, 150]),
            (false, [100, 200, 300], [100, 200, 300]),
            (false, [300, 200, 100], [150, 200, 250]),
        ]
        let keys = ["terminate", "separate", "expandcollapse"].map { "NSStatusItem Preferred Position hiddenbar_\($0)" }
        func save(_ values: [Double?]) {
            for (key, value) in zip(keys, values) { Preferences.store.set(value, forKey: key) }
        }
        func saved() -> [Double?] { keys.map { Preferences.store.object(forKey: $0) as? Double } }
        for (isLTR, before, after) in cases {
            save(before)
            StatusItemPositions.repairIfNeeded(isLTR: isLTR)
            XCTAssertEqual(saved(), after, "\(before)")
        }
        save([300, 200, 900])
        StatusItemPositions.pullArrowInside(isLTR: true)
        XCTAssertEqual(saved(), [300, 200, 150])
        StatusItemPositions.pullArrowInside(isLTR: false)
        XCTAssertEqual(saved(), [300, 200, 250])
        // Nothing to go by, so macOS places them all again.
        save([300, nil, 900])
        StatusItemPositions.pullArrowInside(isLTR: true)
        XCTAssertEqual(saved(), [nil, nil, nil])
    }

    func testTheAlwaysHiddenSeparatorComesBackWhereItWas() {
        Preferences.alwaysHiddenSectionEnabled = true
        launch()
        let key = Self.positionKey("\(Self.autosavePrefix)hiddenbar_terminate")
        Preferences.store.set(432.0, forKey: key)
        Preferences.alwaysHiddenSectionEnabled = false
        NotificationCenter.default.post(name: .alwayHideToggle, object: nil)
        XCTAssertNil(controller.alwaysHiddenItem)
        XCTAssertEqual(Preferences.store.double(forKey: key), 432)
        // The other items were dragged past that place meanwhile.
        let position = "NSStatusItem Preferred Position hiddenbar_"
        for (item, place) in [("expandcollapse", 500.0), ("separate", 600), ("terminate", 432)] {
            Preferences.store.set(place, forKey: position + item)
        }
        Preferences.alwaysHiddenSectionEnabled = true
        NotificationCenter.default.post(name: .alwayHideToggle, object: nil)
        XCTAssertEqual(Preferences.store.double(forKey: position + "terminate"), StatusItemPositions.isLayoutLTR ? 650 : 432)
    }

    // MARK: What is under the pointer

    private let emptyMenuBar = AccessibilityHit(app: 1, role: "AXMenuBar")

    func testAClickOnTheEmptyMenuBarWaitsForTheAnswer() {
        launch()
        controller.handleMenuBarClick()
        XCTAssertTrue(hitTests.isEmpty, "not in the menu bar")
        isMouseInMenuBar = true
        controller.handleMenuBarClick()
        XCTAssertEqual(engine.state, .collapsed)
        hitTests.removeFirst().answer(emptyMenuBar)
        XCTAssertEqual(engine.state, .expanded)
        for other in [nil, AccessibilityHit(app: 1, role: "AXMenuBarItem")] {
            controller.handleMenuBarClick()
            hitTests.removeFirst().answer(other)
            XCTAssertEqual(engine.state, .expanded)
        }
    }

    func testALateAnswerDoesntUndoAnotherClick() {
        launch()
        isMouseInMenuBar = true
        controller.handleMenuBarClick()
        controller.expandCollapseIfNeeded()
        hitTests.removeFirst().answer(emptyMenuBar)
        XCTAssertEqual(engine.state, .expanded)
    }

    // It ended the mode, with the icons back on a shared screen.
    func testAClickOnTheEmptyMenuBarLeavesPresentationMode() {
        launch()
        isMouseInMenuBar = true
        controller.handleMenuBarClick()
        controller.togglePresentationMode()
        hitTests.removeFirst().answer(emptyMenuBar)
        XCTAssertTrue(engine.isPresenting, "turned on before the answer came")
        controller.handleMenuBarClick()
        XCTAssertTrue(hitTests.isEmpty)
        XCTAssertTrue(engine.isPresenting)
    }

    func testAClickOnTheEmptyMenuBarLeavesMenuBarItemsOpen() {
        launch()
        controller.expandCollapseIfNeeded()
        isMouseInMenuBar = true
        controller.handleMenuBarClick()
        controller.prepareForItemManagement { _ in }
        hitTests.removeFirst().answer(emptyMenuBar)
        XCTAssertEqual(engine.state, .expanded, "its icons are being arranged")
        controller.handleMenuBarClick()
        XCTAssertTrue(hitTests.isEmpty)
    }

    func testQuitAppsLeaveTheHiddenIcons() {
        let engine = PeekingEngine()
        self.engine = engine
        launch()
        controller.runningApplicationsChanged(launched: [])
        XCTAssertEqual(engine.quitChecks, [true, false])
    }

    // The question had gone with the app, and waited for the bar's next full read.
    func testAnUndecidedAppThatComesBackIsAskedAboutAgain() throws {
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        let engine = AskingEngine()
        self.engine = engine
        launch()
        controller.runningApplicationsChanged(launched: [finder])
        XCTAssertEqual(engine.askedAgain, [], "the bar is read again, which asks")
        XCTAssertEqual(engine.state, .expanded)
        engine.cachedSections = ["com.apple.finder"]
        controller.runningApplicationsChanged(launched: [finder])
        XCTAssertEqual(engine.askedAgain, [["com.apple.finder"]])
    }

    func testScrollingGoesByWhatShowsWhenTheAnswerComes() {
        launch()
        controller.menuBarWasScrolled(.show)
        controller.menuBarWasScrolled(.show)
        hitTests.removeFirst().answer(emptyMenuBar)
        hitTests.removeFirst().answer(emptyMenuBar)
        XCTAssertEqual(engine.state, .expanded, "not back again")
        controller.menuBarWasScrolled(.hide)
        controller.prepareForItemManagement { _ in }
        hitTests.removeFirst().answer(emptyMenuBar)
        XCTAssertEqual(engine.state, .expanded, "its icons are being arranged")
    }

    func testAClickIntoAWindowHidesOnlyForTheAppInFront() {
        launch()
        func click(_ app: pid_t, meanwhile: () -> Void = {}) {
            controller.handleWindowClick()
            fireLastDelay()
            meanwhile()
            hitTests.removeFirst().answer(AccessibilityHit(app: app, role: "AXWindow"))
        }
        controller.expandCollapseIfNeeded()
        click(8)
        XCTAssertEqual(engine.state, .expanded, "a menu bar app's popover")
        click(7) { controller.prepareForItemManagement { _ in } }
        XCTAssertEqual(engine.state, .expanded, "its icons are being arranged")
        controller.endItemManagement()
        click(7)
        XCTAssertEqual(engine.state, .collapsed)
    }

    // One app that hangs must not make every later click wait its turn and ask it again.
    func testAnAnswerThatComesTooLateIsDropped() {
        let queue = DispatchQueue(label: "test")
        let lock = NSLock()
        var time = 0.0, reads = 0
        var answers: [AccessibilityHit?] = []
        func ask(taking seconds: TimeInterval) {
            AccessibilityHit.run(on: queue, now: { lock.withLock { time } }, read: { [emptyMenuBar] in
                reads += 1
                lock.withLock { time += seconds }
                return emptyMenuBar
            }, deliver: { $0() }, completion: { answers.append($0) })
        }
        ask(taking: 0.1)
        queue.sync {}
        XCTAssertEqual(answers.map(\.?.role), ["AXMenuBar"])
        queue.suspend()
        ask(taking: 2)
        ask(taking: 0)
        queue.resume()
        queue.sync {}
        XCTAssertEqual(reads, 2, "the last one waited too long to be asked")
        XCTAssertEqual(answers.map(\.?.role), ["AXMenuBar", nil, nil])
    }

    // MARK: A lost arrow

    func testRepairingTheArrowKeepsTheRepairedPosition() {
        Preferences.isAutoHide = true
        launch()
        let key = Self.positionKey("\(Self.autosavePrefix)hiddenbar_expandcollapse")
        Preferences.store.set(321.0, forKey: key)
        controller.expandCollapseIfNeeded()
        autoCollapse = nil
        controller.repairArrowPosition()
        XCTAssertEqual(Preferences.store.double(forKey: key), 321)
        XCTAssertNotNil(autoCollapse, "the open bar hides again")
    }

    func testAnArrowThatCantBeRepairedStopsAutoCollapse() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        Preferences.isAutoHide = true
        launch()
        arrowFrame = CGRect(x: -50_000, y: -50_000, width: 20, height: 20)
        for _ in 0..<MenuBarRescue.maxRepairs {
            controller.rescueArrow()
            XCTAssertEqual(engine.state, .expanded)
            engine.state = .collapsed
        }
        autoCollapse = nil
        XCTAssertEqual(autoCollapseTimer?.isValid, true)
        controller.rescueArrow()
        XCTAssertEqual(autoCollapseTimer?.isValid, false, "nor may an earlier one")
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertNil(autoCollapse, "it would lose the arrow again")

        // Hidden by the user, with the arrow back.
        engine.state = .collapsed
        arrowFrame = reachableArrowFrame()
        controller.rescueArrow()
        controller.expandCollapseIfNeeded()
        XCTAssertNotNil(autoCollapse)
    }

    private func reachableArrowFrame() -> CGRect {
        let screen = NSScreen.screens[0]
        let x = StatusItemPositions.isLayoutLTR ? screen.frame.maxX - 100 : screen.frame.minX + 100
        return CGRect(x: x, y: screen.frame.maxY - 24, width: 24, height: 24)
    }

    // It kept saying the arrow can't be reached next to a working arrow.
    func testTheLostArrowNoticeGoesOnceTheArrowIsBack() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        launch()
        func loseTheArrow() {
            arrowFrame = CGRect(x: -50_000, y: -50_000, width: 20, height: 20)
            for _ in 0...MenuBarRescue.maxRepairs {
                XCTAssertFalse(arrowNotice.isShown)
                engine.state = .collapsed
                controller.rescueArrow()
            }
            XCTAssertTrue(arrowNotice.isShown)
        }
        loseTheArrow()
        // Not placed yet says nothing.
        engine.state = .collapsed
        arrowFrame = .zero
        controller.rescueArrow()
        XCTAssertTrue(arrowNotice.isShown)
        arrowFrame = reachableArrowFrame()
        controller.rescueArrow()
        XCTAssertFalse(arrowNotice.isShown)

        // Repaired from Check Your Setup.
        loseTheArrow()
        controller.repairArrowPosition()
        XCTAssertFalse(arrowNotice.isShown)
    }

    // Its new separator is a point wide until the engine sizes it.
    func testRepairingTheArrowLeavesASeparatorToDrag() {
        let engine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: engine))
        engine.expands = 0
        controller.repairArrowPosition()
        XCTAssertEqual(engine.expands, 1)

        launch()
        self.engine.expands = 0
        controller.repairArrowPosition()
        XCTAssertEqual(self.engine.expands, 0, "macOS 27 has no separator to size")
    }

    // Each loss after a repair that worked is a new one.
    func testAnArrowThatWasRepairedCanBeRepairedAgain() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        Preferences.isAutoHide = true
        launch()
        for _ in 0...MenuBarRescue.maxRepairs {
            engine.state = .collapsed
            arrowFrame = CGRect(x: -50_000, y: -50_000, width: 20, height: 20)
            autoCollapse = nil
            controller.rescueArrow()
            XCTAssertNotNil(autoCollapse, "repaired, not given up on")
            engine.state = .collapsed
            arrowFrame = reachableArrowFrame()
            controller.rescueArrow()
        }
    }

    // Before macOS has placed the arrow nothing shows that a repair worked.
    func testAnArrowNotPlacedYetDoesntCountAsRepaired() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty)
        launch()
        for _ in 0...MenuBarRescue.maxRepairs {
            for frame in [CGRect(x: -50_000, y: -50_000, width: 20, height: 20), .zero] {
                engine.state = .collapsed
                arrowFrame = frame
                controller.rescueArrow()
            }
        }
        Preferences.isAutoHide = true
        autoCollapse = nil
        engine.state = .collapsed
        controller.expandCollapseIfNeeded()
        XCTAssertNil(autoCollapse, "given up on")
    }

    // MARK: The separate bar

    private func row(widths: [CGFloat], centers: [CGFloat]) -> (view: HiddenItemsBarView, panel: CGRect, scrolls: Bool) {
        let view = HiddenItemsBarView(frame: .zero)
        view.configure(items: zip(widths, centers).map { width, x in
            HiddenItemsBarItem(image: NSImage(size: CGSize(width: width, height: 20)), sourceRect: CGRect(x: x - width / 2, y: 0, width: width, height: 20),
                               windowNumber: 0)
        }, clickHandler: { _ in })
        let layout = HiddenItemsBarPanelController.layout(
            contentSize: view.preferredContentSize, itemCenters: centers, screenFrame: CGRect(x: 1000, y: 0, width: 800, height: 600),
            visibleFrame: CGRect(x: 1000, y: 0, width: 800, height: 576), menuBarBottom: 576)
        view.frame = CGRect(origin: .zero, size: layout.contentSize)
        return (view, layout.panelFrame, layout.scrolls)
    }

    func testAShortSeparateBarCentresItsIcons() throws {
        let row = row(widths: [24, 30], centers: [1300, 1340])
        XCTAssertEqual(row.panel, CGRect(x: 1240, y: 542, width: 160, height: 30))
        let icons = row.view.layoutItemRects()
        XCTAssertEqual(try XCTUnwrap(icons.first).minX, 160 - (try XCTUnwrap(icons.last)).maxX, accuracy: 0.01)
        XCTAssertFalse(row.scrolls)
    }

    func testTheSeparateBarStaysOnItsScreen() {
        XCTAssertEqual(row(widths: [24], centers: [1010]).panel.minX, 1008)
        XCTAssertEqual(row(widths: [24], centers: [1795]).panel.maxX, 1792)
    }

    func testALongSeparateBarScrollsFromItsFirstIcon() throws {
        let row = row(widths: Array(repeating: 30, count: 40), centers: Array(repeating: 1400, count: 40))
        XCTAssertTrue(row.scrolls)
        XCTAssertEqual(row.panel.width, 784)
        let icons = row.view.layoutItemRects()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(icons.first).minX, 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(icons.last).maxX, row.view.frame.width)
    }

    // MARK: Show Notch Items

    private final class HidingEngine: FakeEngine, HiddenAppReporting {
        func isHiding(_ bundle: String) -> Bool { bundle == "hidden" }
    }

    func testNotchItemsLeaveOutWhatTuckawayHides() {
        engine = HidingEngine()
        launch()
        func isListed(_ bundle: String?, _ path: String = "/Applications/A.app") -> Bool {
            NotchOverflowController.mayShowIcons(bundleURL: URL(fileURLWithPath: path), bundleIdentifier: bundle, isHidden: controller.isHiding)
        }
        XCTAssertFalse(isListed("hidden"))
        XCTAssertTrue(isListed("shown"))
        XCTAssertTrue(isListed(nil))
        XCTAssertFalse(isListed("shown", "/Library/Helper.xpc"))
        engine = FakeEngine()
        launch()
        XCTAssertTrue(isListed("hidden"), "an engine that can't tell hides nothing from the list")
    }

    // MARK: Menus and profiles

    // It took the app out of the profile in use now, which the answer never changed.
    func testUndoingAnAnswerChangesTheProfileItWasGivenIn() {
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        func undo(keep: Bool = true, answeredIn profile: String?) -> [String: [String]] {
            var profiles = MenuBarProfiles()
            profiles.profiles = keep ? ["Work": ["com.new", "com.old"], "Home": ["com.new"]] : ["Work": ["com.old"], "Home": []]
            profiles.active = "Home"
            store.profiles = profiles
            controller.undo(NewAppAnswerUndo(bundle: "com.new", wasKeptVisible: keep, answeredAt: Date(), profile: profile))
            return store.profiles.profiles
        }
        XCTAssertEqual(undo(answeredIn: "Work"), ["Work": ["com.old"], "Home": ["com.new"]])
        XCTAssertEqual(undo(answeredIn: "Home"), ["Work": ["com.new", "com.old"], "Home": []])
        XCTAssertEqual(undo(answeredIn: nil), ["Work": ["com.new", "com.old"], "Home": ["com.new"]])
        XCTAssertEqual(undo(answeredIn: "Deleted"), ["Work": ["com.new", "com.old"], "Home": ["com.new"]])
        XCTAssertEqual(undo(keep: false, answeredIn: "Work"), ["Work": ["com.new", "com.old"], "Home": []])
        controller.newAppAnswer = NewAppAnswerUndo(bundle: "com.new", wasKeptVisible: true, answeredAt: Date(), profile: "Work")
        XCTAssertTrue(controller.renameProfile("Work", to: "Office"))
        XCTAssertEqual(controller.newAppAnswer?.profile, "Office")
        // The answer is part of a layout saved after it.
        controller.newAppAnswer?.profile = nil
        controller.addProfile("Trip", keeping: ["com.new", "com.old"])
        controller.undo(controller.newAppAnswer!)
        XCTAssertEqual(store.profiles.profiles["Trip"], ["com.old"])
        // The same goes for Use Current Layout, if that profile is in use.
        engine.visibleApps = ["com.new", "com.old"]
        for (name, profile) in [("Home", "Office"), ("Trip", "Trip")] {
            controller.newAppAnswer = NewAppAnswerUndo(bundle: "com.new", wasKeptVisible: true, answeredAt: Date(), profile: "Office")
            controller.updateProfileToCurrentLayout(name) { _ in }
            XCTAssertEqual(controller.newAppAnswer?.profile, profile)
        }
    }

    // Renamed or deleted while the Mac's location was looked up.
    func testAPlaceForAProfileThatIsGoneIsRefused() {
        launch()
        var profiles = MenuBarProfiles()
        profiles.profiles = ["Work": []]
        UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles = profiles
        let place = ProfilePlace(latitude: 52, longitude: 4, radius: 250)
        XCTAssertFalse(controller.setPlace(place, forProfile: "Office"))
        XCTAssertTrue(UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles.places.isEmpty)
        XCTAssertTrue(controller.setPlace(nil, forProfile: "Work"))
    }

    func testAnInaccurateOrOldLocationIsntUsed() {
        func isUsable(accuracy: Double, age: TimeInterval) -> Bool {
            let now = Date()
            return ProfileLocationMonitor.isUsable(
                CLLocation(coordinate: CLLocationCoordinate2D(latitude: 52, longitude: 4), altitude: 0, horizontalAccuracy: accuracy,
                           verticalAccuracy: 0, timestamp: now.addingTimeInterval(-age)), maxAge: 600, now: now)
        }
        XCTAssertTrue(isUsable(accuracy: 100, age: 60))
        XCTAssertFalse(isUsable(accuracy: 100, age: 601))
        XCTAssertFalse(isUsable(accuracy: 1000, age: 60))
        XCTAssertFalse(isUsable(accuracy: -1, age: 60))
    }

    func testAProfileThatIsGoneCantBeUpdated() {
        engine.visibleApps = ["a"]
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["One": []])
        var results: [Bool] = []
        controller.updateProfileToCurrentLayout("Gone") { results.append($0) }
        controller.updateProfileToCurrentLayout("One") { results.append($0) }
        XCTAssertEqual(results, [false, true])
        XCTAssertEqual(store.profiles.profiles, ["One": ["a"]])
    }

    func testSavingALayoutThatCantBeReadSaysSo() {
        let present = GeneralSettingsModel.presentAlert
        defer { GeneralSettingsModel.presentAlert = present }
        var messages: [String] = []
        GeneralSettingsModel.presentAlert = { message, detail in
            messages.append(message)
            XCTAssertFalse(detail.isEmpty)
        }
        launch()
        engine.visibleApps = nil
        controller.saveProfile()
        XCTAssertEqual(messages, ["Couldn’t read your menu bar".localized])
        XCTAssertTrue(UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles.names.isEmpty)
    }

    // macOS asks only once, so the button did nothing after that.
    func testAllowingScreenRecordingOpensItsSettings() {
        var requests = 0
        var opened: [String] = []
        Util.requestScreenRecordingPermission(isGranted: false, request: { requests += 1 }, open: { opened.append($0.absoluteString) })
        XCTAssertEqual(requests, 1, "which also puts Tuckaway in the list there")
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.hasSuffix("?Privacy_ScreenCapture"), true)
        Util.requestScreenRecordingPermission(isGranted: true, request: { requests += 1 }, open: { opened.append($0.absoluteString) })
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(opened.count, 1)

        let request = GeneralSettingsModel.requestScreenRecording
        defer { GeneralSettingsModel.requestScreenRecording = request }
        var fixes = 0
        GeneralSettingsModel.requestScreenRecording = { fixes += 1 }
        GeneralSettingsModel().fix(.missingScreenRecording)
        XCTAssertEqual(fixes, 1)
    }

    func testACustomDelayShowsAsTheNearestChoice() {
        XCTAssertEqual([1, 5, 12, 14, 29, 50, 900].map(SelectedSecond.secondToPossition), [0, 0, 1, 2, 3, 4, 4])
    }

    // The main menu never shows, but text fields get ⌘V and the rest from it.
    func testTheMainMenuHandlesTheEditingShortcuts() throws {
        let items = try XCTUnwrap(NSApp.mainMenu).items.flatMap { $0.submenu?.items ?? [] }
        func action(_ key: String) -> Selector? {
            items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == .command }?.action
        }
        XCTAssertEqual(action("v"), #selector(NSText.paste(_:)))
        XCTAssertEqual(action("c"), #selector(NSText.copy(_:)))
        XCTAssertEqual(action("x"), #selector(NSText.cut(_:)))
        XCTAssertEqual(action("a"), #selector(NSText.selectAll(_:)))
        XCTAssertEqual(action("z"), Selector(("undo:")))
        XCTAssertEqual(action("Z"), Selector(("redo:")))
        XCTAssertEqual(action("w"), #selector(NSWindow.performClose(_:)))
        XCTAssertEqual(action(","), #selector(AppDelegate.openSettings(_:)))
        XCTAssertTrue(items.first { $0.keyEquivalent == "," }?.target is AppDelegate)
    }

    // The next app that opened or quit used to notice instead.
    func testDeletingAProfileSwitchesToAnotherOneAnOpenAppTriggers() {
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["One": ["a"], "Two": ["b"]])
        controller.setAppTrigger("com.apple.finder", forProfile: "Two")
        controller.setAppTrigger("com.apple.finder", forProfile: "One")
        let active = store.profiles.active
        XCTAssertNotNil(active)
        controller.deleteProfile(named: active!)
        XCTAssertEqual(store.profiles.active, active == "One" ? "Two" : "One")
    }

    // Return right after picking the profile, or the file, deleted the one and
    // replaced every setting with the other.
    func testReturnAndEscapeCancelWhatCantBeUndone() throws {
        XCTAssertTrue(GeneralSettingsModel.deletionAlert("One").messageText.contains("One"))
        for (alert, answer) in [(GeneralSettingsModel.deletionAlert("One"), "Delete"), (SettingsBackupFlow.replaceAlert(), "Import")] {
            // Before AppKit takes the default button's key over.
            XCTAssertEqual(alert.buttons.map(\.keyEquivalent), ["", "\r"])
            XCTAssertEqual(alert.buttons.map(\.title), [answer.localized, "Cancel".localized])
            XCTAssertEqual(alert.buttons.map(\.hasDestructiveAction), [true, false])
            let target = ButtonLog()
            alert.buttons.forEach {
                $0.target = target
                $0.action = #selector(ButtonLog.pressed(_:))
            }
            alert.layout()
            func pressed(_ characters: String, _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], unmodified: String? = nil) throws -> [String] {
                target.titles = []
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                                           characters: characters, charactersIgnoringModifiers: unmodified ?? characters,
                                                           isARepeat: false, keyCode: keyCode))
                _ = alert.window.performKeyEquivalent(with: event)
                return target.titles
            }
            let cancel = ["Cancel".localized]
            XCTAssertEqual(try pressed("\u{1b}", 53), cancel)
            XCTAssertEqual(try pressed(".", 47, .command), cancel)
            XCTAssertEqual(try pressed(".", 43, [.command, .shift]), cancel, "French")
            XCTAssertEqual(try pressed(".", 47, .command, unmodified: "ю"), cancel, "Russian")
            XCTAssertEqual(try pressed(".", 47, [.command, .shift], unmodified: ">"), [], "⇧⌘. on a U.S. keyboard")
            XCTAssertEqual(try pressed("\u{1b}", 53, .option), [])
            XCTAssertEqual(try pressed("\u{1b}", 53, .shift), [])
            XCTAssertEqual(try pressed(".", 47), [])
            XCTAssertEqual(try pressed(".", 47, [.command, .option]), [])
            XCTAssertEqual(try pressed("a", 0, .command), [])
        }
    }

    func testRenamingAProfileFromSettings() throws {
        try XCTSkipUnless(StatusBarController.supportsPresentationMode)
        let request = GeneralSettingsModel.requestName, present = GeneralSettingsModel.presentAlert
        defer { (GeneralSettingsModel.requestName, GeneralSettingsModel.presentAlert) = (request, present) }
        GeneralSettingsModel.presentAlert = { message, _ in XCTFail(message) }
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["Home": ["a"], "Work": ["b"]])
        let model = GeneralSettingsModel()
        model.findController = { [unowned self] in controller }
        model.refreshProfiles()
        var answers: [String?] = [], typed: [String] = []
        GeneralSettingsModel.requestName = {
            typed.append($3)
            return answers.isEmpty ? nil : answers.removeFirst()
        }
        answers = ["Home", " Office "]
        model.renameProfile("Work")
        XCTAssertEqual(typed, ["Work", "Home"], "taken")
        XCTAssertEqual(store.profiles.profiles, ["Home": ["a"], "Office": ["b"]])
        model.refreshProfiles()
        model.renameProfile("Office")
        XCTAssertEqual(store.profiles.names, ["Home", "Office"], "cancelled")
        GeneralSettingsModel.requestName = { [unowned self] _, _, _, _ in
            controller.deleteProfile(named: "Office")
            model.refreshProfiles()
            return "Studio"
        }
        model.renameProfile("Office")
        XCTAssertEqual(store.profiles.names, ["Home"], "deleted from the arrow's menu meanwhile")
    }

    private final class ButtonLog: NSObject {
        var titles: [String] = []
        @objc func pressed(_ sender: NSButton) { titles.append(sender.title) }
    }

    // It closed, and the name was gone.
    func testAnEmptyOrTakenProfileNameIsAskedForAgain() {
        let request = GeneralSettingsModel.requestName
        defer { GeneralSettingsModel.requestName = request }
        var answers: [String?] = [], asked: [[String]] = []
        GeneralSettingsModel.requestName = { _, detail, _, typed in
            asked.append([detail, typed])
            return answers.isEmpty ? nil : answers.removeFirst()
        }
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["One": ["a"]])
        let detail = "It keeps the apps that are visible right now.".localized
        let taken = String(format: "A profile named “%@” already exists.".localized, "One")
        answers = [" ", " One ", "", nil]
        controller.nameProfile(keeping: ["b"])
        XCTAssertEqual(asked, [[detail, ""], [detail, ""], [taken, "One"], [detail, ""]])
        XCTAssertEqual(store.profiles.profiles, ["One": ["a"]], "cancelled")
        answers = ["One", "Two "]
        controller.nameProfile(keeping: ["b"])
        XCTAssertEqual(store.profiles.profiles, ["One": ["a"], "Two": ["b"]])
        // Renaming one to its own name changes nothing, and isn't a clash.
        answers = ["One"]
        XCTAssertEqual(GeneralSettingsModel.askForProfileName("", button: "", current: "One", isTaken: { _ in true }), "One")
    }

    // One slip in the menu lost it, with its schedule, place and shortcut.
    func testDeletingAProfileFromTheMenuAsksFirst() throws {
        let confirm = GeneralSettingsModel.confirmDeletingProfile
        defer { GeneralSettingsModel.confirmDeletingProfile = confirm }
        var asked: [String] = [], answer = false
        GeneralSettingsModel.confirmDeletingProfile = { asked.append($0); return answer }
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["One": ["a"], "Two": ["b"]])
        func deleteTwo() throws {
            let profiles = try XCTUnwrap(controller.getContextMenu().item(withTitle: "Profiles".localized)?.submenu)
            let item = try XCTUnwrap(profiles.item(withTitle: "Delete Profile".localized)?.submenu?.item(withTitle: "Two"))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        try deleteTwo()
        XCTAssertEqual(asked, ["Two"])
        XCTAssertEqual(store.profiles.names, ["One", "Two"])
        answer = true
        try deleteTwo()
        XCTAssertEqual(store.profiles.names, ["One"])
    }

    func testDeletingAnotherProfileKeepsTheOneTheUserPicked() {
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["One": ["a"], "Two": ["b"], "Mine": ["c"]])
        controller.setAppTrigger("com.apple.finder", forProfile: "Two")
        controller.setAppTrigger("com.apple.finder", forProfile: "One")
        let triggered = store.profiles.active!
        store.profiles.active = "Mine"
        controller.deleteProfile(named: triggered)
        XCTAssertEqual(store.profiles.active, "Mine")
        controller.runningApplicationsChanged(launched: [])
        XCTAssertEqual(store.profiles.active, "Mine", "nor when the next app opens")
    }

    func testProfileTimesSurviveTheClocksChanging() {
        for minute in stride(from: 0, to: 24 * 60, by: 5) {
            let time = Calendar.current.dateComponents([.hour, .minute], from: GeneralSettingsModel.date(atMinute: minute))
            XCTAssertEqual(time.hour! * 60 + time.minute!, minute)
        }
        XCTAssertEqual(Calendar.current.component(.year, from: GeneralSettingsModel.date(atMinute: 0)), 2001,
                       "a day without a clock change, not today")
    }

    // MARK: Menu Bar Items

    // They were recognised by their English and Chinese names.
    func testMacOSsOwnItemsAreRecognisedInEveryLanguage() {
        func item(_ bundle: String) -> ManagedMenuBarItem {
            ManagedMenuBarItem(id: "a", element: AXUIElementCreateSystemWide(), bundleIdentifier: bundle, appName: "Centre de contrôle",
                               title: "Wi-Fi", icon: nil, position: .zero, size: .zero, section: .visible)
        }
        XCTAssertEqual(item("com.apple.controlcenter").primaryName, "Wi-Fi")
        XCTAssertEqual(item("com.apple.systemuiserver").primaryName, "Wi-Fi")
        XCTAssertEqual(item("com.other").primaryName, "Centre de contrôle")
    }

    // NSTableView reports no clicked row for the space below the last one.
    func testRightClickingEmptySpaceOffersNothingForTheSelectedIcon() throws {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        let item = ManagedMenuBarItem(id: "a", element: AXUIElementCreateSystemWide(), bundleIdentifier: "com.a", appName: "A",
                                      title: "", icon: nil, position: .zero, size: CGSize(width: 20, height: 20), section: .hidden)
        manager.apply(found: [item], accessibilityTrusted: true)
        let table = try XCTUnwrap(manager.tables[.hidden])
        let menu = try XCTUnwrap(table.menu)
        table.selectRowIndexes([0], byExtendingSelection: false)
        XCTAssertEqual(table.selectedRow, 0)

        manager.currentEventType = { .rightMouseDown }
        manager.menuNeedsUpdate(menu)
        XCTAssertTrue(menu.items.isEmpty)
        manager.currentEventType = { .keyDown }
        manager.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.count, 2, "Hidden and Visible")
    }

    private func managedItem(_ id: String, x: CGFloat, _ section: MenuBarSection = .hidden) -> ManagedMenuBarItem {
        // Not a real element: moving it in the bar does nothing.
        ManagedMenuBarItem(id: id, element: AXUIElementCreateSystemWide(), bundleIdentifier: "com.\(id)", appName: id, title: "",
                           icon: nil, position: CGPoint(x: x, y: 0), size: CGSize(width: 20, height: 20), section: section)
    }

    // It stayed on the row, so the next key moved another icon.
    func testTheSelectionInMenuBarItemsStaysOnItsIcon() throws {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        let hidden = try XCTUnwrap(manager.tables[.hidden]), visible = try XCTUnwrap(manager.tables[.visible])
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(manager.view)
        let items = [managedItem("a", x: 0), managedItem("b", x: 100), managedItem("c", x: 200)]
        manager.apply(found: items, accessibilityTrusted: true)
        hidden.selectRowIndexes([1], byExtendingSelection: false)
        XCTAssertTrue(window.makeFirstResponder(hidden))
        manager.apply(found: [managedItem("x", x: -100)] + items, accessibilityTrusted: true)
        XCTAssertEqual(hidden.selectedRow, 2)
        XCTAssertEqual(visible.selectedRow, -1)
        // On the other side of the arrow now, keys go on with it there.
        manager.apply(found: [items[0], managedItem("b", x: 500, .visible), items[2]], accessibilityTrusted: true)
        XCTAssertEqual(hidden.selectedRow, -1)
        XCTAssertEqual(visible.selectedRow, 0)
        XCTAssertTrue(window.firstResponder === visible)
        manager.apply(found: [items[0]], accessibilityTrusted: true)
        XCTAssertEqual(hidden.selectedRow, -1, "gone")
        // Each list has a selection; the one in focus is what keys act on.
        for focus in [MenuBarSection.hidden, .visible] {
            manager.apply(found: [items[0], managedItem("v", x: 500, .visible)], accessibilityTrusted: true)
            hidden.selectRowIndexes([0], byExtendingSelection: false)
            visible.selectRowIndexes([0], byExtendingSelection: false)
            XCTAssertTrue(window.makeFirstResponder(manager.tables[focus]))
            manager.apply(found: [managedItem("a", x: 400, .visible), managedItem("v", x: 500, .visible)], accessibilityTrusted: true)
            XCTAssertEqual(visible.selectedRow, focus == .hidden ? 0 : 1)
            XCTAssertTrue(window.firstResponder === visible)
        }
    }

    // Without access to the icons there is nothing to drop, and one thing to do.
    func testMenuBarItemsWithoutAccessAsksOnlyForThat() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        manager.apply(found: [], accessibilityTrusted: false)
        XCTAssertEqual(said, [manager.accessLabel.stringValue])
        XCTAssertFalse(manager.permissionButton.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(manager.accessLabel.stringValue.isEmpty)
        XCTAssertTrue(manager.listsView.isHidden)
        manager.apply(found: [managedItem("a", x: 0)], accessibilityTrusted: true)
        XCTAssertTrue(manager.permissionButton.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(manager.listsView.isHidden)
        XCTAssertEqual(manager.emptyLabels[.hidden]?.isHidden, true)
        XCTAssertEqual(manager.emptyLabels[.visible]?.isHidden, false, "a place to drop it")
        manager.apply(found: [], accessibilityTrusted: true)
        XCTAssertFalse(manager.listsView.isHidden)
        XCTAssertTrue(manager.emptyLabels.values.allSatisfy(\.isHidden), "nothing to drop")
        XCTAssertEqual(said.last, manager.statusLabel.stringValue)
    }

    // An app too busy to answer was missing from the lists without a word.
    func testMenuBarItemsNamesAppsThatDidNotAnswer() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        manager.apply(found: [managedItem("a", x: 0)], busyApps: ["Busy"], accessibilityTrusted: true)
        XCTAssertTrue(manager.statusLabel.stringValue.contains("Busy"))
        XCTAssertEqual(said, [manager.statusLabel.stringValue])
        manager.endItemManagement = {}
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        manager.statusLabel.stringValue = ""
        NotificationCenter.default.post(name: .profileChanged, object: nil)
        XCTAssertTrue(manager.statusLabel.stringValue.contains("Busy"))
        // It answers when the bar is read again after a move.
        manager.apply(found: [managedItem("a", x: 0)], accessibilityTrusted: true, onlyIfChanged: true)
        XCTAssertFalse(manager.statusLabel.stringValue.contains("Busy"))
        // The app it couldn't be moved past hangs: both are said.
        manager.moveFailure = "a move failed"
        manager.statusLabel.stringValue = "a move failed"
        manager.apply(found: [managedItem("a", x: 0)], accessibilityTrusted: true, onlyIfChanged: true)
        XCTAssertEqual(manager.statusLabel.stringValue, "a move failed")
        manager.apply(found: [managedItem("a", x: 0)], busyApps: ["Busy"], accessibilityTrusted: true, onlyIfChanged: true)
        XCTAssertTrue(manager.statusLabel.stringValue.hasPrefix("a move failed "))
        XCTAssertTrue(manager.statusLabel.stringValue.contains("Busy"))
        XCTAssertEqual(said.last?.contains("Busy"), true)
        XCTAssertEqual(said.last?.contains("a move failed"), false, "read out when it failed")
        manager.moveFailure = nil
        manager.apply(found: [], busyApps: ["Busy"], accessibilityTrusted: true)
        XCTAssertTrue(manager.statusLabel.stringValue.contains("Busy"), "not that there are none")
    }

    // Menu Bar Items with readings of the bar that end when the test says so.
    private final class HeldReadings {
        typealias Scan = MenuBarItemManagerViewController.Scan
        private(set) var held: [(Scan?) -> Void] = []
        private(set) var started = 0
        let manager = MenuBarItemManagerViewController()

        init() {
            _ = manager.view
            manager.isTrusted = { true }
            manager.endItemManagement = {}
            manager.moveInBar = { _ in }
            manager.barReader = { [weak self] in
                { self?.started += 1; self?.held.append($0) }
            }
        }

        func endWithoutABar() { held.removeFirst()(nil) }

        func end(_ items: [ManagedMenuBarItem], busyApps: [String] = []) {
            held.removeFirst()(Scan(items: items, busyApps: busyApps))
        }

        func ids(_ section: MenuBarSection) -> Int { manager.tables[section]!.numberOfRows }
    }

    func testAFailedMoveIsStillSaidAfterARefreshAskedForBeforeIt() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        manager.moveFailure = "failed before"
        manager.refreshButton.target.map { _ = ($0 as! NSObject).perform(manager.refreshButton.action) }
        XCTAssertNil(manager.moveFailure, "asking for a refresh is done with it")
        XCTAssertEqual(bar.started, 1, "one reading at a time")
        manager.moveFailure = "a move failed"
        bar.end([a])
        XCTAssertEqual(bar.started, 2, "the refresh asked for meanwhile")
        bar.end([a])
        XCTAssertEqual(manager.statusLabel.stringValue, "a move failed")
        XCTAssertEqual(bar.started, 2)
    }

    // Read in the middle of a move, or before it, an icon jumped back.
    func testAReadingThatAMoveOvertookIsNotShown() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([a])
        manager.movesInFlight = 1
        manager.moveDidFinish()
        XCTAssertEqual(bar.started, 2)
        manager.movesInFlight = 1
        manager.moveDidFinish()
        bar.end([managedItem("a", x: 900, .visible)])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [1, 0], "from before the second move ended")
        XCTAssertEqual(bar.started, 3)
        bar.end([managedItem("a", x: 900, .visible)])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [0, 1])
        XCTAssertEqual(bar.started, 3)
    }

    // The re-check after a move finds no place for the arrow now and then.
    func testAQuietReadingWithoutABarKeepsWhatIsShown() {
        let bar = HeldReadings(), manager = bar.manager
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([managedItem("a", x: 0)])
        manager.movesInFlight = 1
        manager.moveFailure = "a move failed"
        manager.statusLabel.stringValue = "a move failed"
        manager.moveDidFinish()
        bar.endWithoutABar()
        XCTAssertEqual(manager.statusLabel.stringValue, "a move failed")
        XCTAssertEqual(bar.ids(.hidden), 1)
        manager.refreshButton.target.map { _ = ($0 as! NSObject).perform(manager.refreshButton.action) }
        bar.endWithoutABar()
        XCTAssertEqual(manager.statusLabel.stringValue, Self.unread, "the user asked")
    }

    private static let unread = "The menu bar couldn’t be read, so the lists may be wrong. Refresh to try again.".localized

    // It said the lists show where the icon is, while they showed where it was dropped.
    func testAFailedMoveSaysWhereTheIconIsOnlyOnceThatIsKnown() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        let failed = String(format: "Couldn’t place %@ exactly.".localized, a.primaryName)
        let known = String(format: "Couldn’t place %@ exactly; the lists show where it ended up.".localized, a.primaryName)
        func failAMove() {
            manager.movesInFlight = 1
            manager.moveDidFail(a)
            XCTAssertTrue(manager.statusLabel.stringValue.hasPrefix(failed))
            XCTAssertNotEqual(manager.statusLabel.stringValue, known)
            XCTAssertEqual(said, [failed])
            manager.moveDidFinish()
        }
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([a.moved(to: .visible)])
        failAMove()
        bar.end([a])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [1, 0])
        XCTAssertEqual(manager.statusLabel.stringValue, known)
        XCTAssertEqual(said, [failed], "the rows say the rest")
        XCTAssertEqual(bar.started, 2)

        // Its app hangs.
        said = []
        failAMove()
        bar.end([managedItem("b", x: 50)], busyApps: ["Busy"])
        XCTAssertTrue(manager.statusLabel.stringValue.hasPrefix(failed + " "))
        XCTAssertTrue(manager.statusLabel.stringValue.contains("Busy"))

        // The bar can't be read, then it can.
        said = []
        failAMove()
        bar.endWithoutABar()
        XCTAssertEqual(manager.statusLabel.stringValue, failed + " " + String(format: "No answer from %@, so some icons may be missing. Refresh to try again.".localized, "Busy"))
        XCTAssertEqual(bar.started, 5, "a second try")
        bar.end([a])
        XCTAssertEqual(manager.statusLabel.stringValue, known)

        // Nor the second time.
        said = []
        failAMove()
        bar.endWithoutABar()
        bar.endWithoutABar()
        XCTAssertEqual(bar.started, 7, "not over and over")
        XCTAssertEqual(manager.statusLabel.stringValue, failed + " " + Self.unread)
        XCTAssertEqual(said, [failed, Self.unread])

        // After a reading, a move that works says nothing, whatever the next one.
        manager.forgetFailedMove()
        for hasBar in [true, false] {
            manager.movesInFlight = 1
            manager.moveDidFinish()
            hasBar ? bar.end([a]) : bar.endWithoutABar()
            XCTAssertEqual(manager.statusLabel.stringValue, "")
        }
        XCTAssertEqual(bar.started, 9)

        // Every failure gets its second try.
        said = []
        failAMove()
        bar.endWithoutABar()
        XCTAssertEqual(bar.started, 11)
        bar.end([a])
    }

    // Behind a full-screen app no app has icons, and the lists went empty.
    func testAReadingWithoutAnyIconIsNotShown() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([a])
        manager.movesInFlight = 1
        manager.moveDidFail(a)
        manager.moveDidFinish()
        bar.end([])
        XCTAssertEqual(bar.ids(.hidden), 1)
        guard bar.started == 3 else { return XCTFail("no second try") }
        bar.end([], busyApps: ["Busy"])
        XCTAssertEqual(bar.ids(.hidden), 1)
        XCTAssertTrue(manager.statusLabel.stringValue.hasSuffix(Self.unread))
        XCTAssertEqual(bar.started, 3)
        // A profile that switches meanwhile doesn't make the lists right.
        NotificationCenter.default.post(name: .profileChanged, object: nil)
        XCTAssertTrue(manager.statusLabel.stringValue.hasSuffix(Self.unread))
        // Nor does a move that works, which ends the message about the other.
        manager.forgetFailedMove()
        manager.movesInFlight = 1
        manager.moveDidFinish()
        bar.end([])
        bar.end([])
        XCTAssertEqual(manager.statusLabel.stringValue, Self.unread)
        XCTAssertEqual(bar.started, 5)
        manager.movesInFlight = 1
        manager.moveDidFinish()
        bar.end([a])
        XCTAssertEqual(manager.statusLabel.stringValue, "")
        // Access taken away is something else.
        manager.isTrusted = { false }
        manager.movesInFlight = 1
        manager.moveDidFinish()
        bar.end([])
        XCTAssertFalse(manager.accessView.isHidden)
    }

    // Taken for one kept by name, whose icon is elsewhere, it was passed over, so
    // the next icon landed on its wrong side.
    func testAnIconJustMovedIntoVisibleCountsAsBeingThere() throws {
        try XCTSkipUnless(MenuBarEngineFactory.usesNativeVisibility)
        let bar = HeldReadings(), manager = bar.manager
        let a = managedItem("a", x: 100), v = managedItem("v", x: 500, .visible)
        let arrow = CGRect(x: 400, y: 0, width: 20, height: 20)
        manager.layout = MenuBarManagementLayout(separatorFrame: arrow, expandCollapseFrame: arrow, alwaysHiddenFrame: nil)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        func steps() -> [String] { manager.moveActions(for: v).map(\.name).filter { ["Move Up".localized, "Move Down".localized].contains($0) } }
        bar.end([a, v])
        XCTAssertEqual(steps(), [])
        func moveA() throws { try move(0, of: .hidden, "Visible") }
        func move(_ row: Int, of section: MenuBarSection, _ title: String) throws {
            let table = try XCTUnwrap(manager.tables[section]), menu = try XCTUnwrap(table.menu)
            table.selectRowIndexes([row], byExtendingSelection: false)
            manager.currentEventType = { .keyDown }
            manager.menuNeedsUpdate(menu)
            let entry = try XCTUnwrap(menu.items.first { $0.title == title.localized })
            _ = manager.perform(try XCTUnwrap(entry.action), with: entry)
        }
        try moveA()
        XCTAssertEqual(steps().count, 1)
        // It didn't get there.
        manager.moveDidFail(a, wasNewlyVisible: true)
        XCTAssertEqual(steps(), [])
        manager.moveDidFinish()
        // It did, and only then couldn't be put elsewhere in the list.
        bar.end([a, v])
        try moveA()
        manager.moveDidFail(a.moved(to: .visible), wasNewlyVisible: false)
        XCTAssertEqual(steps().count, 1)
        manager.moveDidFinish()
        // Out of it and back in, the last in vain.
        bar.end([a, v])
        try moveA()
        try move(0, of: .visible, "Hidden")
        try moveA()
        XCTAssertEqual(steps().count, 1)
        manager.moveDidFail(a, wasNewlyVisible: false)
        XCTAssertEqual(steps(), [])
        (0..<3).forEach { _ in manager.moveDidFinish() }
        // Kept by name, so never there, and not moved past the arrow either.
        let kept = managedItem("k", x: 100, .visible)
        bar.end([kept, v])
        XCTAssertEqual(steps(), [])
        try move(0, of: .visible, "Move Down")
        manager.moveDidFail(kept, wasNewlyVisible: true)
        XCTAssertEqual(steps(), [])
        manager.moveDidFinish()
        // Read there again although listed as Visible: that one is kept by name.
        bar.end([a, v])
        try moveA()
        manager.moveDidFinish()
        bar.end([a.moved(to: .visible), v])
        XCTAssertEqual(steps(), [])
    }

    func testAProgramWithoutAnAppBundleIsFoundWhenTheMoveIsAboutIt() {
        let tool = URL(fileURLWithPath: "/usr/local/bin/tool"), app = URL(fileURLWithPath: "/Applications/A.app")
        XCTAssertTrue(MenuBarItemDragger.isAsked(1, bundle: app, owners: []))
        XCTAssertFalse(MenuBarItemDragger.isAsked(1, bundle: tool, owners: [2]))
        XCTAssertTrue(MenuBarItemDragger.isAsked(2, bundle: tool, owners: [2]))
        XCTAssertTrue(MenuBarItemDragger.isAsked(2, bundle: nil, owners: [2]))
    }

    // Right to left the first of an app's icons is its most visible one.
    func testAnAppIsJudgedByItsMostHiddenIcon() {
        var item = managedItem("a", x: 100)
        XCTAssertEqual(item.outermostCenter(isLTR: false).x, 110)
        item.lastCenter = CGPoint(x: 300, y: 0)
        XCTAssertEqual(item.outermostCenter(isLTR: true).x, 110)
        XCTAssertEqual(item.moved(to: .visible).outermostCenter(isLTR: false).x, 300)
    }

    // Right to left, with icons on both sides of the arrow: others can go before its
    // first one, but not after its last.
    func testAnAppAcrossTheArrowRightToLeftIsStillPassed() throws {
        try XCTSkipUnless(MenuBarEngineFactory.usesNativeVisibility)
        let bar = HeldReadings(), manager = bar.manager
        manager.isLTR = false
        let arrow = CGRect(x: 400, y: 0, width: 20, height: 20)
        manager.layout = MenuBarManagementLayout(separatorFrame: arrow, expandCollapseFrame: arrow, alwaysHiddenFrame: nil)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        let a = managedItem("a", x: 50, .visible)
        var s = managedItem("s", x: 100, .visible)
        s.lastCenter = CGPoint(x: 500, y: 10)
        // Its other icon, grouped with the first one.
        let other = ManagedMenuBarItem(id: "s2", element: AXUIElementCreateSystemWide(), bundleIdentifier: "com.s", appName: "s", title: "",
                                       icon: nil, position: CGPoint(x: 490, y: 0), size: CGSize(width: 20, height: 20), section: .visible)
        bar.end([a, s, other])
        XCTAssertEqual(bar.ids(.visible), 2)
        XCTAssertTrue(manager.moveActions(for: a).map(\.name).contains("Move Down".localized))
        XCTAssertEqual(manager.splitApps(in: [a, s]), ["s"])
        manager.isLTR = true
        XCTAssertEqual(manager.splitApps(in: [a, s]), ["a", "s"], "both are left of the arrow")
    }

    // Reading the bar opens it.
    func testAFailedMoveIsNotReadAgainOnceMenuBarItemsIsLeft() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        manager.viewDidAppear()
        bar.end([a])
        manager.movesInFlight = 1
        manager.moveDidFail(a)
        manager.moveDidFinish()
        manager.viewWillDisappear()
        bar.endWithoutABar()
        XCTAssertEqual(bar.started, 2)
    }

    // The refresh was asked for before the move failed.
    func testARefreshThatCantReadTheBarAfterAFailedMoveTriesAgainOpenly() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        manager.moveDidFail(a)
        bar.endWithoutABar()
        XCTAssertEqual(bar.started, 2)
        XCTAssertFalse(manager.refreshButton.isEnabled)
        bar.endWithoutABar()
        XCTAssertTrue(manager.refreshButton.isEnabled)
        XCTAssertTrue(manager.statusLabel.stringValue.hasSuffix(Self.unread))
        XCTAssertEqual(bar.started, 2)
        XCTAssertEqual(said.count, 2)
        XCTAssertEqual(said.last, Self.unread, "the move was read out when it failed")
    }

    // One the user asked for ends with a status, so it starts again instead.
    func testARefreshThatAMoveOvertookStartsAgainOnceItEnds() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0), moved = managedItem("a", x: 900, .visible)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([a])
        func refresh() { manager.refreshButton.target.map { _ = ($0 as! NSObject).perform(manager.refreshButton.action) } }
        // Still moving when the reading ends.
        refresh()
        manager.movesInFlight = 1
        bar.end([moved])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [1, 0])
        XCTAssertEqual(bar.started, 2, "not over and over during the move")
        XCTAssertTrue(manager.refreshButton.isEnabled)
        manager.moveDidFinish()
        XCTAssertEqual(bar.started, 3)
        XCTAssertFalse(manager.refreshButton.isEnabled)
        // Another one starts and ends during that one.
        manager.movesInFlight = 1
        manager.moveDidFinish()
        bar.end([a])
        XCTAssertEqual(bar.started, 4)
        XCTAssertFalse(manager.refreshButton.isEnabled)
        bar.end([moved], busyApps: ["Busy"])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [0, 1])
        XCTAssertTrue(manager.statusLabel.stringValue.contains("Busy"))
        XCTAssertTrue(manager.refreshButton.isEnabled)
        XCTAssertEqual(bar.started, 4)
    }

    func testAnOvertakenReadingIsNotShownWhateverItFound() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0), moved = managedItem("a", x: 900, .visible)
        manager.viewDidAppear()
        // The arrow had no place in the bar just then.
        manager.movesInFlight = 1
        manager.moveDidFinish()
        bar.endWithoutABar()
        XCTAssertEqual(bar.started, 2)
        bar.end([a])
        XCTAssertEqual(manager.statusLabel.stringValue, "")
        // The move ends while the user is on another tab.
        manager.movesInFlight = 1
        manager.moveDidFinish()
        manager.movesInFlight = 1
        manager.viewWillDisappear()
        manager.moveDidFinish()
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([moved])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [1, 0])
        XCTAssertEqual(bar.started, 4)
        bar.end([moved])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [0, 1])
        XCTAssertEqual(bar.started, 4)
    }

    // Keeping an app visible (macOS 27) moves nothing in the bar, so no move
    // ending asks for another reading.
    func testKeepingAnAppVisibleDuringAReadingReadsTheBarAgain() throws {
        try XCTSkipUnless(MenuBarEngineFactory.usesNativeVisibility && !MenuBarLayoutStore.shared.hasAccess)
        let bar = HeldReadings(), manager = bar.manager
        let own = ManagedMenuBarItem(id: "own", element: AXUIElementCreateApplication(getpid()), bundleIdentifier: "com.own", appName: "own",
                                     title: "", icon: nil, position: .zero, size: CGSize(width: 20, height: 20), section: .hidden)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([own])
        manager.movesInFlight = 1
        manager.moveDidFinish()
        let hidden = try XCTUnwrap(manager.tables[.hidden]), menu = try XCTUnwrap(hidden.menu)
        hidden.selectRowIndexes([0], byExtendingSelection: false)
        manager.currentEventType = { .keyDown }
        manager.menuNeedsUpdate(menu)
        let entry = try XCTUnwrap(menu.items.first { $0.title == "Visible".localized })
        _ = manager.perform(try XCTUnwrap(entry.action), with: entry)
        XCTAssertEqual(manager.movesInFlight, 0)
        bar.end([own])
        XCTAssertEqual([bar.ids(.hidden), bar.ids(.visible)], [0, 1])
        XCTAssertEqual(bar.started, 3)
    }

    func testAProfileSwitchDuringAQuietReadingUpdatesTheStatus() {
        let bar = HeldReadings(), manager = bar.manager, a = managedItem("a", x: 0)
        manager.viewDidAppear()
        defer { manager.viewWillDisappear() }
        bar.end([a], busyApps: ["Busy"])
        func switchProfile() -> Bool {
            manager.statusLabel.stringValue = "old"
            NotificationCenter.default.post(name: .profileChanged, object: nil)
            return manager.statusLabel.stringValue != "old"
        }
        manager.movesInFlight = 1
        manager.moveDidFinish()
        XCTAssertTrue(switchProfile())
        bar.end([a], busyApps: ["Busy"])
        manager.refreshButton.target.map { _ = ($0 as! NSObject).perform(manager.refreshButton.action) }
        XCTAssertFalse(switchProfile(), "it says the bar is being read")
        bar.end([a])
    }

    // Named "hide" and "show" by macOS, the eyes were read out next to the titles.
    func testVoiceOverHasNoPicturesToReadInMenuBarItems() throws {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        manager.apply(found: [managedItem("a", x: 0)], accessibilityTrusted: true)
        func roles(in element: Any) -> [NSAccessibility.Role] {
            guard let element = element as? NSAccessibilityProtocol else { return [] }
            return [element.accessibilityRole()].compactMap { $0 } + (element.accessibilityChildren() ?? []).flatMap(roles)
        }
        let row = try XCTUnwrap(manager.tableView(XCTUnwrap(manager.tables[.hidden]), viewFor: nil, row: 0))
        for view in [manager.view, row] {
            XCTAssertTrue(roles(in: view).contains(.staticText))
            XCTAssertFalse(roles(in: view).contains(.image))
        }
    }

    // Settings is drawn again for every key held while recording a shortcut.
    func testSettingsLooksUpTheAppsOfAProfileOnce() throws {
        try XCTSkipUnless(StatusBarController.supportsPresentationMode)
        let suite = TestDefaults("StatusBarControllerTests.names"), store = Preferences.store
        Preferences.store = suite.defaults
        defer { Preferences.store = store; suite.remove() }
        UserDefaultsMenuBarProfilesStore(defaults: suite.defaults).profiles = MenuBarProfiles(profiles: ["Work": ["com.b", "com.a"]])
        let model = GeneralSettingsModel()
        var lookups = 0
        model.lookUpAppName = { lookups += 1; return $0 == "com.b" ? "Alpha" : "Beta" }
        model.refreshProfiles()
        for _ in 0..<3 { XCTAssertEqual(model.appNamesSorted(inProfile: "Work"), ["Alpha", "Beta"]) }
        XCTAssertEqual(model.namedApps(inProfile: "Work").map(\.bundle), ["com.b", "com.a"])
        XCTAssertEqual(lookups, 2)
        model.lookUpAppName = { $0 }
        model.cameBack()
        XCTAssertEqual(model.appNamesSorted(inProfile: "Work"), ["com.a", "com.b"], "removed while Tuckaway was in the background")
        UserDefaultsMenuBarProfilesStore(defaults: suite.defaults).profiles = MenuBarProfiles(profiles: ["Work": ["com.a"]])
        model.refreshProfiles()
        XCTAssertEqual(model.appNamesSorted(inProfile: "Work"), ["com.a"])
    }

    // The app a profile follows is named in its row and its menu.
    func testAProfilesRowNamesTheAppItFollowsOnce() throws {
        try XCTSkipUnless(StatusBarController.supportsPresentationMode)
        let suite = TestDefaults("StatusBarControllerTests.summary"), store = Preferences.store
        Preferences.store = suite.defaults
        defer { Preferences.store = store; suite.remove() }
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": []], appTriggers: ["Work": "com.b", "Home": "com.c"])
        let saved = UserDefaultsMenuBarProfilesStore(defaults: suite.defaults)
        saved.profiles = profiles
        let model = GeneralSettingsModel()
        var lookups: [String] = []
        model.lookUpAppName = { lookups.append($0); return $0.uppercased() }
        model.refreshProfiles()
        let followed = String(format: "While %@ is open".localized, "COM.B")
        for _ in 0..<3 {
            XCTAssertEqual(model.summary(ofProfile: "Work"), "\(followed)\u{00A0}· COM.A")
            XCTAssertEqual(model.name(ofApp: "com.b"), "COM.B")
        }
        XCTAssertEqual(lookups.sorted(), ["com.a", "com.b"])
        // In use because of it, which its row says next to the name.
        profiles.appsChanged(running: ["com.b"])
        saved.profiles = profiles
        model.refreshProfiles()
        XCTAssertNotNil(model.activeProfileReason)
        XCTAssertEqual(model.summary(ofProfile: "Work"), "COM.A")
        XCTAssertTrue(model.summary(ofProfile: "Home").contains("COM.C"))
        // Picked by hand it says only that it's in use.
        profiles.active = "Work"
        saved.profiles = profiles
        model.refreshProfiles()
        XCTAssertNil(model.activeProfileReason)
        XCTAssertEqual(model.summary(ofProfile: "Work"), "\(followed)\u{00A0}· COM.A")
    }

    func testOnlyTheEndOfAnAppsNameIsItsExtension() {
        XCTAssertEqual(["Mail.app", "Mail", "My.apple Notes", "Foo.app Helper.app"].map(GeneralSettingsModel.withoutExtension),
                       ["Mail", "Mail", "My.apple Notes", "Foo.app Helper"])
    }

    // Finding the Mac can take half a minute, and nothing showed meanwhile.
    func testAProfilesRowSaysTheLocationIsBeingFound() {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        VoiceOver.post = { _ in }
        let model = GeneralSettingsModel()
        var answers: [(CLLocation?) -> Void] = []
        model.findLocation = { answers.append($0) }
        var alerts: [() -> Void] = [], asked: [String] = []
        model.afterMainQueue = { alerts.append($0) }
        model.placeFound = { name, _ in asked.append(name) }
        model.chooseProfilePlace("Work")
        XCTAssertEqual(model.locatingProfile, "Work")
        XCTAssertTrue(model.summary(ofProfile: "Work").hasSuffix("No apps".localized), "what the row says otherwise stays")
        XCTAssertNotEqual(model.summary(ofProfile: "Work"), model.summary(ofProfile: "Home"))
        model.chooseProfilePlace("Home")
        answers[0](nil)
        XCTAssertEqual(model.locatingProfile, "Home", "asked again for another one")
        // Renamed before the answer, and once more in an alert still open after it.
        model.didRenameProfile("Work", to: "Office")
        XCTAssertEqual(model.locatingProfile, "Home")
        model.didRenameProfile("Home", to: "House")
        answers[1](nil)
        model.didRenameProfile("House", to: "Flat")
        XCTAssertEqual(model.locatingProfile, "Flat")
        XCTAssertEqual(alerts.count, 1)
        alerts[0]()
        XCTAssertNil(model.locatingProfile)
        XCTAssertEqual(asked, ["Flat"])
        // Asked for another one while the alert was open.
        model.chooseProfilePlace("Work")
        answers[2](nil)
        model.chooseProfilePlace("Home")
        alerts[1]()
        XCTAssertEqual(model.locatingProfile, "Home")
        XCTAssertEqual(asked, ["Flat"])
    }

    private final class FakeLocationManager: CLLocationManager {
        var calls: [String] = []
        var status = CLAuthorizationStatus.authorizedAlways
        override var authorizationStatus: CLAuthorizationStatus { status }
        override var location: CLLocation? { nil }
        override func startUpdatingLocation() { calls.append("start") }
        override func stopUpdatingLocation() { calls.append("stop") }
        override func requestLocation() { calls.append("request") }
        override func requestAlwaysAuthorization() { calls.append("ask") }
    }

    // Core Location takes no request while updates run, and calls one off when they
    // start or stop; the answer never came.
    func testFindingTheMacWhileUpdatesRunStartsThemOver() {
        let manager = FakeLocationManager(), monitor = ProfileLocationMonitor(manager: manager)
        let here = CLLocation(coordinate: .init(latitude: 1, longitude: 2), altitude: 0, horizontalAccuracy: 50, verticalAccuracy: 0, timestamp: Date())
        var answers: [CLLocation?] = []
        monitor.currentLocation { answers.append($0) }
        XCTAssertEqual(manager.calls, ["request"])
        monitor.setMonitoring(false)
        XCTAssertEqual(manager.calls, ["request", "stop", "request"], "a profile deleted meanwhile")
        monitor.setMonitoring(true)
        monitor.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(answers.count, 0, "updates go on trying")
        monitor.locationManager(manager, didUpdateLocations: [here])
        XCTAssertEqual(answers, [here])
        manager.calls = []
        monitor.currentLocation { answers.append($0) }
        XCTAssertEqual(manager.calls, ["stop", "start"])
        monitor.locationManager(manager, didFailWithError: CLError(.denied))
        XCTAssertEqual(answers, [here, nil])
        manager.calls = []
        monitor.setMonitoring(false)
        XCTAssertEqual(manager.calls, ["stop"], "nobody is waiting")
        monitor.currentLocation { answers.append($0) }
        monitor.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(answers.count, 3, "the only try")
    }

    func testAnswersOnceMacOSMayTellWhereTheMacIs() {
        for isMonitoring in [true, false] {
            let manager = FakeLocationManager(), monitor = ProfileLocationMonitor(manager: manager)
            manager.status = .notDetermined
            monitor.setMonitoring(isMonitoring)
            monitor.currentLocation { _ in }
            XCTAssertEqual(manager.calls, ["stop", "ask"])
            manager.calls = []
            manager.status = .authorizedAlways
            var told = false
            let token = NotificationCenter.default.addObserver(forName: .locationPermissionChanged, object: nil, queue: nil) { _ in
                told = true
            }
            defer { NotificationCenter.default.removeObserver(token) }
            monitor.locationManagerDidChangeAuthorization(manager)
            XCTAssertTrue(told)
            XCTAssertEqual(manager.calls, isMonitoring ? ["start"] : ["stop", "request"])
        }
    }

    // Once Tuckaway may arrange the bar, moving it back only drags its icon.
    func testAnIconDraggedOutOfVisibleCanStayInTheProfile() {
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a", "com.b"]])
        profiles.active = "Work"
        store.profiles = profiles
        controller.stopKeepingVisible("com.a", changingProfile: false)
        XCTAssertEqual(store.profiles.profiles["Work"], ["com.a", "com.b"])
        controller.stopKeepingVisible("com.a")
        XCTAssertEqual(store.profiles.profiles["Work"], ["com.b"])
    }

    func testChangingAProfileThatIsGoneSaysSo() {
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["Work": ["a"]])
        XCTAssertTrue(controller.setSchedule(ProfileSchedule(start: 1, end: 2), forProfile: "Work"))
        XCTAssertTrue(controller.setAppTrigger("com.none", forProfile: "Work"))
        let before = store.profiles
        XCTAssertFalse(controller.setSchedule(ProfileSchedule(start: 1, end: 2), forProfile: "Gone"))
        XCTAssertFalse(controller.setAppTrigger("com.none", forProfile: "Gone"))
        XCTAssertEqual(store.profiles, before)
    }

    func testCancellingAllowMovingIconsIsNotAFailure() {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        var answer: Bool?
        manager.requestLayoutAccess = { $1(answer) }
        manager.layoutAccessPressed()
        XCTAssertEqual(manager.statusLabel.stringValue, "")
        answer = false
        manager.layoutAccessPressed()
        XCTAssertNotEqual(manager.statusLabel.stringValue, "", "another folder")
    }

    // ⌘ is held and the pointer frozen until this ends.
    func testADragPastAnAppThatHangsEndsSoon() {
        var clock: TimeInterval = 0, posts = 0
        func pass(readTakes: TimeInterval, x: @escaping () -> CGFloat?) -> (point: CGPoint, passed: Bool) {
            (clock, posts) = (0, 0)
            return MenuBarItemDragger.passing(from: .zero, step: 6, neighbourStart: 100,
                                              neighbourX: { clock += readTakes; return x() }, now: { clock }, post: { _ in posts += 1 })
        }
        XCTAssertFalse(pass(readTakes: 0.25, x: { nil }).passed)
        XCTAssertLessThanOrEqual(clock, MenuBarItemDragger.dragLimit + 0.25)
        // One reading that fails doesn't end it.
        let slid = pass(readTakes: 0.01, x: { posts == 3 ? nil : posts < 15 ? 100 : 90 })
        XCTAssertTrue(slid.passed)
        XCTAssertEqual(slid.point.x, 90)
        XCTAssertFalse(pass(readTakes: 0.01, x: { 100 }).passed)
        XCTAssertEqual(posts, 40)
    }

    func testMenuBarItemsListsTheIconsOnceAccessIsGiven() {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        manager.endItemManagement = {}
        var trusted = false, active = true, scans = 0, requests = 0
        manager.isTrusted = { trusted }
        manager.isAppActive = { active }
        manager.requestAccess = { requests += 1 }
        manager.rescan = { scans += 1 }
        manager.viewDidAppear()
        manager.apply(found: [], accessibilityTrusted: false)
        let names = [.accessibilityPermissionChanged, NSApplication.didBecomeActiveNotification]
        func post() { names.forEach { NotificationCenter.default.post(name: $0, object: nil) } }
        post()
        manager.permissionPressed()
        XCTAssertEqual(scans, 0, "still not allowed")
        XCTAssertEqual(requests, 1)
        let prompt = "Enable Tuckaway in System Settings, then come back here.".localized
        XCTAssertEqual(manager.accessLabel.stringValue, prompt)
        manager.apply(found: [], accessibilityTrusted: false)
        XCTAssertEqual(manager.accessLabel.stringValue, prompt, "pressed while a scan was running")
        (trusted, active) = (true, false)
        post()
        XCTAssertEqual(scans, 0, "still in System Settings")
        active = true
        post()
        XCTAssertEqual(scans, 2, "either one is enough")
        manager.permissionPressed()
        XCTAssertEqual(scans, 3)
        XCTAssertEqual(requests, 1, "no prompt for what's already allowed")
        manager.apply(found: [managedItem("a", x: 0)], accessibilityTrusted: true)
        post()
        XCTAssertEqual(scans, 3, "coming back later leaves the lists alone")
        manager.apply(found: [], accessibilityTrusted: false)
        active = false
        manager.apply(found: [], accessibilityTrusted: true)
        XCTAssertEqual(scans, 3, "allowed during a scan, but still in System Settings")
        active = true
        manager.apply(found: [], accessibilityTrusted: true)
        XCTAssertEqual(scans, 4, "allowed during a scan")
        manager.viewWillDisappear()
        post()
        manager.apply(found: [], accessibilityTrusted: true)
        XCTAssertEqual(scans, 4, "not on another tab")
    }

    func testTheButtonsUnderTheListsStayAtTheEdge() {
        Preferences.alwaysHiddenSectionEnabled = true
        let manager = MenuBarItemManagerViewController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = manager.view
        for found in [[managedItem("a", x: 0)], [], [managedItem("a", x: 0)]] {
            manager.apply(found: found, accessibilityTrusted: true)
            manager.statusLabel.stringValue = found.isEmpty ? manager.statusLabel.stringValue : "Short"
            // The label settles its wrapping in the second pass.
            for _ in 0..<2 {
                manager.view.needsLayout = true
                manager.view.layoutSubtreeIfNeeded()
            }
            let button = manager.refreshButton
            let frame = button.convert(button.alignmentRect(forFrame: button.bounds), to: manager.view)
            XCTAssertEqual(manager.view.userInterfaceLayoutDirection == .leftToRight ? 640 - frame.maxX : frame.minX, 20, accuracy: 1)
        }
    }

    func testOnlyARowThatIsCutShortHasItsFullNameAsToolTip() throws {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        manager.apply(found: [ManagedMenuBarItem(id: "a", element: AXUIElementCreateSystemWide(), bundleIdentifier: "com.long", appName: "A Long Name",
                                                 title: "CPU usage", icon: nil, position: .zero, size: CGSize(width: 20, height: 20), section: .hidden)],
                      accessibilityTrusted: true)
        let table = try XCTUnwrap(manager.tables[.hidden])
        let row = try XCTUnwrap(manager.tableView(table, viewFor: nil, row: 0))
        for (width, toolTip) in [(400, nil), (120, "A Long Name\nCPU usage"), (400, nil)] as [(CGFloat, String?)] {
            row.frame = NSRect(x: 0, y: 0, width: width, height: 30)
            row.needsLayout = true
            row.layoutSubtreeIfNeeded()
            XCTAssertEqual(row.toolTip, toolTip, "\(width)")
        }
    }

    func testMovingAnIconWithTheKeyboardKeepsItSelectedAndSaysWhere() throws {
        let post = VoiceOver.post
        defer { VoiceOver.post = post }
        var said: [String] = []
        VoiceOver.post = { said.append($0) }
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        let hidden = try XCTUnwrap(manager.tables[.hidden]), visible = try XCTUnwrap(manager.tables[.visible])
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(manager.view)
        manager.moveInBar = { _ in }
        manager.apply(found: [managedItem("a", x: 0), managedItem("b", x: 100), managedItem("v", x: 500, .visible)], accessibilityTrusted: true)
        hidden.selectRowIndexes([1], byExtendingSelection: false)
        XCTAssertTrue(window.makeFirstResponder(hidden))
        manager.currentEventType = { .keyDown }
        func pick(_ title: String, in table: NSTableView) throws {
            let menu = try XCTUnwrap(table.menu)
            manager.menuNeedsUpdate(menu)
            let entry = try XCTUnwrap(menu.items.first { $0.title == title.localized })
            _ = try XCTUnwrap(entry.target as? NSObject).perform(XCTUnwrap(entry.action), with: entry)
        }
        manager.statusLabel.stringValue = "An earlier move failed"
        try pick("Move Up", in: hidden)
        XCTAssertEqual(hidden.selectedRow, 0)
        XCTAssertEqual(said, ["b, 1/2"])
        XCTAssertNotEqual(manager.statusLabel.stringValue, "An earlier move failed")
        try pick("Visible", in: hidden)
        XCTAssertEqual(hidden.selectedRow, -1)
        XCTAssertGreaterThanOrEqual(visible.selectedRow, 0)
        XCTAssertTrue(window.firstResponder === visible)
        XCTAssertEqual(said.last, "b, " + "Visible".localized)
    }

    // The lists are built in code, in a window that doesn't work out Tab's order.
    func testTabReachesEveryListInMenuBarItems() throws {
        let settings = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil)
            .instantiateController(withIdentifier: "MainWindow") as? PreferencesWindowController)
        let window = try XCTUnwrap(settings.window)
        XCTAssertFalse(window.isVisible)
        let tabs = try XCTUnwrap(window.contentViewController as? NSTabViewController)
        tabs.selectedTabViewItemIndex = 1
        let manager = try XCTUnwrap(tabs.tabViewItems[1].viewController as? MenuBarItemManagerViewController)
        let start = try XCTUnwrap(manager.tables[.hidden])
        var reached: [NSView] = [start]
        while let next = reached.last?.nextValidKeyView, !reached.contains(next) { reached.append(next) }
        XCTAssertTrue(reached.contains(try XCTUnwrap(manager.tables[.visible])), "\(reached)")
    }

    func testMenuBarItemsOffersMovingWithinAList() throws {
        let manager = MenuBarItemManagerViewController()
        _ = manager.view
        // Not a real element: moving it in the bar does nothing.
        let items = ["a", "b", "c"].enumerated().map { index, id in
            ManagedMenuBarItem(id: id, element: AXUIElementCreateSystemWide(), bundleIdentifier: "com.\(id)", appName: id, title: "",
                               icon: nil, position: CGPoint(x: 100 * index, y: 0), size: CGSize(width: 20, height: 20), section: .hidden)
        }
        manager.apply(found: items, accessibilityTrusted: true)
        let table = try XCTUnwrap(manager.tables[.hidden])
        let menu = try XCTUnwrap(table.menu)
        manager.currentEventType = { .keyDown }
        func offered(row: Int) -> [String] {
            table.selectRowIndexes([row], byExtendingSelection: false)
            manager.menuNeedsUpdate(menu)
            return menu.items.map(\.title).filter { [ "Move Up".localized, "Move Down".localized ].contains($0) }
        }
        XCTAssertEqual(offered(row: 0), ["Move Down".localized])
        XCTAssertEqual(offered(row: 1), ["Move Up".localized, "Move Down".localized])
        XCTAssertEqual(offered(row: 2), ["Move Up".localized])
        XCTAssertEqual(manager.moveActions(for: items[2]).map(\.name).first, "Move Up".localized)
        XCTAssertFalse(manager.moveActions(for: items[2]).map(\.name).contains("Move Down".localized))

        // A move keeps the cells, but not what their rows can do.
        let cell = try XCTUnwrap(manager.tableView(table, viewFor: nil, row: 2))
        func cellSteps() -> [String] {
            (cell.accessibilityCustomActions() ?? []).map(\.name).filter { ["Move Up".localized, "Move Down".localized].contains($0) }
        }
        XCTAssertEqual(cellSteps(), ["Move Up".localized])
        let first = ManagedMenuBarItem(id: "c", element: AXUIElementCreateSystemWide(), bundleIdentifier: "com.c", appName: "c", title: "",
                                       icon: nil, position: CGPoint(x: -100, y: 0), size: CGSize(width: 20, height: 20), section: .hidden)
        manager.apply(found: [first] + items.dropLast(), accessibilityTrusted: true)
        XCTAssertEqual(cellSteps(), ["Move Down".localized])
        manager.apply(found: [first.moved(to: .visible)] + items.dropLast(), accessibilityTrusted: true)
        XCTAssertEqual(cell.accessibilityCustomActions()?.map(\.name), ["Hidden".localized])
    }

    // MARK: Shortcuts

    // Its row isn't in Settings, so the keys couldn't be freed either.
    func testShortcutsOfMissingFeaturesDontTakeTheirKeys() {
        func key(_ keyCode: UInt32) -> GlobalKeybindPreferences {
            GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                     carbonFlags: 1 << 8, characters: "h", keyCode: keyCode)
        }
        Preferences.globalKey = key(1)
        Preferences.presentationModeKey = key(2)
        Preferences.findHiddenIconKey = key(3)
        Preferences.profileShortcuts = ["Work": key(4)]
        XCTAssertEqual(ShortcutKind.saved(presentation: false, find: false).map(\.0), [.toggle])
        XCTAssertEqual(ShortcutKind.saved(presentation: true, find: true).map(\.0), [.toggle, .presentation, .find, .profile("Work")])
    }

    // Deleting a profile, say, registers them all again.
    func testShortcutsRegisteredWhileRecordingStayPaused() throws {
        guard StatusBarController.supportsPresentationMode else { throw XCTSkip("Profiles need macOS 27") }
        let key = GlobalKeybindPreferences(function: false, control: true, command: true, shift: true, option: true, capsLock: false,
                                           carbonFlags: 0x1B00, characters: nil, keyCode: 80)
        UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles = MenuBarProfiles(profiles: ["Work": ["a"]])
        Preferences.profileShortcuts = ["Work": key]
        let delegate = AppDelegate()
        delegate.pauseHotKeys(true)
        delegate.registerProfileHotKeys()
        XCTAssertEqual(delegate.profileHotKeys.map(\.isPaused), [true])
        XCTAssertTrue(delegate.profileHotKeys.first is UnregisteredShortcut, "never the developer's real keys")
        delegate.pauseHotKeys(false)
        XCTAssertEqual(delegate.profileHotKeys.map(\.isPaused), [false])
        delegate.pauseHotKeys(true)
    }

    func testDeletingAndRenamingAProfileUpdatesItsShortcut() {
        launch()
        let workKey = GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                               carbonFlags: 1 << 8, characters: "w", keyCode: 13)
        let homeKey = GlobalKeybindPreferences(function: false, control: false, command: true, shift: false, option: false, capsLock: false,
                                               carbonFlags: 1 << 8, characters: "h", keyCode: 4)
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]])
        Preferences.profileShortcuts = ["Work": workKey, "Home": homeKey]

        // A rejected rename leaves existing shortcuts untouched.
        XCTAssertFalse(controller.renameProfile("Work", to: "Home"))
        XCTAssertEqual(Preferences.profileShortcuts["Work"]?.isSameCombo(as: workKey), true)
        XCTAssertEqual(Preferences.profileShortcuts["Home"]?.isSameCombo(as: homeKey), true)

        // Renaming to the same name keeps the shortcut under that name.
        XCTAssertTrue(controller.renameProfile("Work", to: "Work"))
        XCTAssertEqual(Preferences.profileShortcuts["Work"]?.isSameCombo(as: workKey), true)

        // Renaming migrates the shortcut to the new profile name without disturbing others.
        XCTAssertTrue(controller.renameProfile("Work", to: "Office"))
        XCTAssertNil(Preferences.profileShortcuts["Work"])
        XCTAssertEqual(Preferences.profileShortcuts["Office"]?.isSameCombo(as: workKey), true)
        XCTAssertEqual(Preferences.profileShortcuts["Home"]?.isSameCombo(as: homeKey), true)

        // Deleting a profile prunes only its own shortcut.
        controller.deleteProfile(named: "Office")
        XCTAssertNil(Preferences.profileShortcuts["Office"])
        XCTAssertEqual(Preferences.profileShortcuts["Home"]?.isSameCombo(as: homeKey), true)
    }

    func testClickingTheArrowWithoutAccessibilityOpensPreferences() {
        isAccessibilityMissing = true
        engine.canCollapse = false
        launch(collapsed: false)
        XCTAssertEqual(preferencesOpened, 0)

        // Clicking the arrow while expanded and missing Accessibility opens preferences instead of silently failing.
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(preferencesOpened, 1)
        XCTAssertEqual(engine.state, .expanded)

        // Expanding a collapsed bar does not open preferences.
        engine.state = .collapsed
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(preferencesOpened, 1)
        XCTAssertEqual(engine.state, .expanded)

        // Once Accessibility is granted, collapsing no longer opens preferences.
        isAccessibilityMissing = false
        engine.canCollapse = true
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(preferencesOpened, 1)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testActiveAppIconKeepsPreviousAppWhenTuckawayActivatesAndClearsWhenDisabled() throws {
        let finder = try XCTUnwrap(NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" })
        XCTAssertEqual(NSRunningApplication.current.bundleIdentifier, Bundle.main.bundleIdentifier)
        let activeEngine = ActiveAppEngine()
        engine = activeEngine
        Preferences.showActiveAppIcon = true
        launch()

        // Activating another app passes its bundle identifier to the engine.
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: finder])
        XCTAssertEqual(activeEngine.activeApp, "com.apple.finder")

        // Tuckaway itself coming forward keeps the previous app's icon shown.
        let callsBeforeSelfActivation = activeEngine.activeAppHistory.count
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        XCTAssertEqual(activeEngine.activeApp, "com.apple.finder")
        XCTAssertEqual(activeEngine.activeAppHistory.count, callsBeforeSelfActivation)

        // Turning the setting off clears the active app icon to nil.
        Preferences.showActiveAppIcon = false
        XCTAssertNil(activeEngine.activeApp)
        XCTAssertEqual(activeEngine.activeAppHistory.count, callsBeforeSelfActivation + 1)

        // While disabled, subsequent app activations continue to keep the active app cleared.
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: finder])
        XCTAssertNil(activeEngine.activeApp)
    }

    func testCommandDragSuspendsAndResumesAlwaysHiddenWhileExpanded() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
        }
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        let dragEngine = CommandDragEngine()
        engine = dragEngine
        launch()
        controller.expandCollapseIfNeeded()
        dragEngine.isHoldingRestriction = true
        delays = []
        isMouseInMenuBar = true

        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(dragEngine.suspendCalls, 1)
        XCTAssertTrue(dragEngine.isCommandDragSuspended)
        XCTAssertEqual(dragEngine.state, .expanded)

        controller.handleCommandKeyEvent(try command([]))
        XCTAssertEqual(dragEngine.resumeCalls, 0, "waits for settle delay before re-hiding Always Hidden")
        isMouseInMenuBar = false
        performDelays()
        XCTAssertEqual(dragEngine.resumeCalls, 1)
        XCTAssertFalse(dragEngine.isCommandDragSuspended)
    }

    func testCommandDragSuspendsWhenCollapsedWithHiddenSeparators() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
        }
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        let dragEngine = CommandDragEngine()
        engine = dragEngine
        launch()
        dragEngine.isHoldingRestriction = true
        isMouseInMenuBar = true

        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertEqual(dragEngine.suspendCalls, 1)
        XCTAssertEqual(dragEngine.state, .expanded)

        controller.handleCommandKeyEvent(try command([]))
        isMouseInMenuBar = false
        performDelays()
        XCTAssertEqual(dragEngine.state, .collapsed)
    }

    func testLockingWhileHeldOpenByExternalDisplayRestoresHoldOnWake() {
        Preferences.expandWhenExternalDisplayConnected = true
        Preferences.collapseWhenLocked = true
        launch()
        externalDisplays = [2]
        displaysChange()
        XCTAssertEqual(engine.state, .expanded)

        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .collapsed)

        postToWorkspace(NSWorkspace.didWakeNotification)
        performDelays()
        XCTAssertEqual(engine.state, .expanded, "external display hold is restored after wake while still docked")
    }

    func testMenuBarItemsDuringCommandSettleDoesNotStrandCommandDragSuspension() throws {
        func command(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
        }
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        let dragEngine = CommandDragEngine()
        engine = dragEngine
        launch()
        controller.expandCollapseIfNeeded()
        dragEngine.isHoldingRestriction = true
        isMouseInMenuBar = true

        controller.handleCommandKeyEvent(try command(.command))
        XCTAssertTrue(dragEngine.isCommandDragSuspended)
        controller.handleCommandKeyEvent(try command([]))
        isMouseInMenuBar = false

        // Opening Menu Bar Items within the 2s settle window cancels the pending timer;
        // closing it must still resume Always Hidden instead of stranding suspension.
        controller.prepareForItemManagement { _ in }
        controller.endItemManagement()
        XCTAssertFalse(dragEngine.isCommandDragSuspended)
        XCTAssertEqual(dragEngine.alwaysHidden?.separatorHidden, true)
    }

    func testWakeWithExternalDisplayPreservesAlwaysHiddenSettleDelay() {
        Preferences.expandWhenExternalDisplayConnected = true
        Preferences.collapseWhenLocked = true
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.areSeparatorsHidden = true
        launch()
        externalDisplays = [2]
        displaysChange()
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(engine.state, .collapsed)

        delays = []
        engine.alwaysHidden = nil
        postToWorkspace(NSWorkspace.didWakeNotification)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertFalse(delays.isEmpty, "settle delay for Always Hidden must survive external-display expand")
        performDelays()
        XCTAssertEqual(engine.alwaysHidden?.separatorHidden, true)
    }

    func testLockedScreenStaysCollapsedAcrossDisplayWakeUntilUnlocked() {
        Preferences.expandWhenExternalDisplayConnected = true
        Preferences.collapseWhenLocked = true
        launch()
        externalDisplays = [2]
        displaysChange()
        XCTAssertEqual(engine.state, .expanded)

        controller.handleScreenLocked()
        XCTAssertEqual(engine.state, .collapsed)
        postToWorkspace(NSWorkspace.screensDidSleepNotification)
        postToWorkspace(NSWorkspace.screensDidWakeNotification)
        performDelays()
        XCTAssertEqual(engine.state, .collapsed, "must stay collapsed while screen is still locked")

        controller.handleScreenUnlocked()
        XCTAssertEqual(engine.state, .expanded, "restores external display hold once unlocked")
    }

    func testAutoCollapseDoesNotRacePendingSettleCollapse() {
        Preferences.isAutoHide = true
        launch()
        autoCollapse = nil
        postToWorkspace(NSWorkspace.didWakeNotification)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertNil(autoCollapse, "auto-collapse must not arm while settle collapse is pending")
    }

    func testConfigurationDragCollapseRespectsItemManagementAndExternalDisplay() throws {
        Preferences.showHiddenItemsInSeparateBar = true
        Preferences.expandWhenExternalDisplayConnected = true
        let separatorEngine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: separatorEngine))
        for _ in 0...20 where separatorEngine.collapses == 0 { fireLastDelay() }
        XCTAssertEqual(separatorEngine.state, .collapsed)

        let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: .command,
                                                    timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [],
                                                  timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        isMouseInMenuBar = true
        controller.handleConfigurationDragEvent(drag)
        XCTAssertEqual(separatorEngine.state, .expanded)

        // If an external display takes hold before the drag ends, the drag timer must not collapse it.
        externalDisplays = [2]
        displaysChange()
        delays = []
        controller.handleConfigurationDragEvent(up)
        performDelays()
        XCTAssertEqual(separatorEngine.state, .expanded)
    }

    func testConfigurationDragCollapseDefersWhileManagingItems() throws {
        Preferences.showHiddenItemsInSeparateBar = true
        let separatorEngine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: separatorEngine))
        for _ in 0...20 where separatorEngine.collapses == 0 { fireLastDelay() }
        XCTAssertEqual(separatorEngine.state, .collapsed)

        let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: .command,
                                                    timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        isMouseInMenuBar = true
        controller.handleConfigurationDragEvent(drag)
        XCTAssertEqual(separatorEngine.state, .expanded)

        // Opening Menu Bar Items while temporarily expanded for a configuration drag must
        // keep the bar open while managing, then collapse once Menu Bar Items closes.
        isMouseInMenuBar = false
        controller.prepareForItemManagement { _ in }
        performDelays()
        XCTAssertEqual(separatorEngine.state, .expanded)
        controller.endItemManagement()
        performDelays()
        XCTAssertEqual(separatorEngine.state, .collapsed)
    }

    func testLockedScreenStaysCollapsedWhenExternalDisplayReconnectsWhileLocked() {
        Preferences.expandWhenExternalDisplayConnected = true
        Preferences.collapseWhenLocked = true
        launch()
        externalDisplays = [2]
        displaysChange()
        XCTAssertEqual(engine.state, .expanded)

        controller.handleScreenLocked()
        XCTAssertEqual(engine.state, .collapsed)

        // Display drops HPD during sleep and reconnects at the Lock Screen: must stay collapsed.
        externalDisplays = []
        displaysChange()
        performDelays()
        XCTAssertEqual(engine.state, .collapsed)
        externalDisplays = [2]
        displaysChange()
        performDelays()
        XCTAssertEqual(engine.state, .collapsed, "must not expand on Lock Screen when display reconnects")

        // Once unlocked with the external display still attached, restore the hold.
        controller.handleScreenUnlocked()
        XCTAssertEqual(engine.state, .expanded)
    }

    // Menu Bar Items keeps the bar open as the Mac locks. Without auto-collapse only
    // the display's going hides it again.
    func testUnpluggingWhileLockedHidesTheBarTheDisplayHeldOpen() {
        Preferences.expandWhenExternalDisplayConnected = true
        Preferences.collapseWhenLocked = true
        Preferences.isAutoHide = false
        launch()
        externalDisplays = [2]
        displaysChange()
        XCTAssertEqual(engine.state, .expanded)

        controller.prepareForItemManagement { _ in }
        controller.handleScreenLocked()
        externalDisplays = []
        displaysChange()
        performDelays()
        XCTAssertEqual(engine.state, .expanded, "the icons are being arranged")
        controller.handleScreenUnlocked()
        controller.endItemManagement()
        performDelays()
        XCTAssertEqual(engine.state, .collapsed)

        // And nothing of the hold is left: the bar opened by hand hides by itself.
        Preferences.isAutoHide = true
        autoCollapse = nil
        controller.expandCollapseIfNeeded()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertNotNil(autoCollapse)
    }

    func testSelectSeparateBarDisplayFallsBackToDisplayContainingItems() throws {
        let laptop = MenuBarDisplay(identifier: "laptop",
                                    appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                    accessibilityFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let external = MenuBarDisplay(identifier: "external",
                                      appKitFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                                      accessibilityFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))
        let a = MenuBarInventoryItem(bundleIdentifier: "com.a", frame: CGRect(x: 400, y: 0, width: 22, height: 24))
        let b = MenuBarInventoryItem(bundleIdentifier: "com.b", frame: CGRect(x: 200, y: 0, width: 22, height: 24))

        // Arrow is on external, but AX items live on laptop -> falls back to laptop, sorted by minX.
        let picked = try XCTUnwrap(StatusBarController.selectSeparateBarDisplay(
            items: [a, b], preferredDisplay: external, displays: [laptop, external]
        ))
        XCTAssertEqual(picked.display.identifier, "laptop")
        XCTAssertEqual(picked.items.compactMap(\.bundleIdentifier), ["com.b", "com.a"])

        // When preferred display has items, it wins even if another display has more.
        let c = MenuBarInventoryItem(bundleIdentifier: "com.c", frame: CGRect(x: 2000, y: 0, width: 22, height: 24))
        let preferred = try XCTUnwrap(StatusBarController.selectSeparateBarDisplay(
            items: [a, b, c], preferredDisplay: external, displays: [laptop, external]
        ))
        XCTAssertEqual(preferred.display.identifier, "external")
        XCTAssertEqual(preferred.items.compactMap(\.bundleIdentifier), ["com.c"])

        // With none there, the display with the most, and the first of two alike.
        let other = MenuBarDisplay(identifier: "other",
                                   appKitFrame: CGRect(x: -1000, y: 0, width: 1000, height: 800),
                                   accessibilityFrame: CGRect(x: -1000, y: 0, width: 1000, height: 800))
        func pick(_ items: [MenuBarInventoryItem]) -> String? {
            StatusBarController.selectSeparateBarDisplay(items: items, preferredDisplay: other,
                                                         displays: [external, laptop, other])?.display.identifier
        }
        XCTAssertEqual(pick([a, b, c]), "laptop")
        XCTAssertEqual(pick([a, c]), "external")
        XCTAssertNil(pick([]))
    }

    func testReSelectingCurrentDisplayProfileDoesNotOverrideNewerTrigger() throws {
        var profiles = MenuBarProfiles(profiles: ["Desk": ["com.a"], "Meet": ["com.b"]],
                                       active: "Desk", displayProfile: "Desk")
        profiles.displaysChanged(external: true)
        profiles.setAppTrigger("us.zoom.xos", for: "Meet", now: .init())
        profiles.appsChanged(running: ["us.zoom.xos"])
        XCTAssertEqual(profiles.active, "Meet")

        externalDisplays = [2]
        launch()
        let store = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store)
        store.profiles = profiles

        let menu = controller.getContextMenu()
        let profilesSubmenu = try XCTUnwrap(menu.item(withTitle: "Profiles".localized)?.submenu)
        let displaySubmenu = try XCTUnwrap(profilesSubmenu.item(withTitle: "When a Display Is Connected".localized)?.submenu)
        let deskItem = try XCTUnwrap(displaySubmenu.item(withTitle: "Desk"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(deskItem.action), to: deskItem.target, from: deskItem))

        XCTAssertEqual(store.profiles.active, "Meet", "re-selecting the current display profile must not override an active trigger")
    }

    func testArrowAccessibilityLabelImagePositionSeparatorTooltipsAndCollapsedSpacerAccessibility() {
        Preferences.showHiddenIconCount = true
        Preferences.alwaysHiddenSectionEnabled = true
        Preferences.spacerCount = 1
        let peeker = PeekingEngine()
        peeker.hiddenItems = [
            MenuBarInventoryItem(bundleIdentifier: "com.a", frame: CGRect(x: 100, y: 0, width: 22, height: 24)),
            MenuBarInventoryItem(bundleIdentifier: "com.b", frame: CGRect(x: 130, y: 0, width: 22, height: 24)),
            MenuBarInventoryItem(bundleIdentifier: "com.c", frame: CGRect(x: 160, y: 0, width: 22, height: 24)),
        ]
        controller = StatusBarController(environment: environment(engine: peeker))
        for _ in 0...20 where peeker.collapses == 0 { fireLastDelay() }

        XCTAssertEqual(controller.separatorItem.button?.toolTip, "Separator".localized)
        XCTAssertEqual(controller.alwaysHiddenItem?.button?.toolTip, "Always-hidden separator".localized)

        XCTAssertEqual(controller.toggleItem.button?.imagePosition, .imageLeading)
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(),
                       "\("Show hidden icons".localized), \(String(format: "%d icons".localized, 3))")

        controller.togglePresentationMode()
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Presentation Mode".localized)
        let three = peeker.hiddenItems
        peeker.hiddenItems = Array(three.prefix(1))
        controller.togglePresentationMode()
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(),
                       "\("Show hidden icons".localized), \("1 icon".localized)")
        peeker.hiddenItems = three

        // Asked for during a collapse it starts later, and macOS can end it.
        peeker.isPresenting = true
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Presentation Mode".localized)
        peeker.isPresenting = false
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(),
                       "\("Show hidden icons".localized), \(String(format: "%d icons".localized, 3))")

        controller.expandCollapseIfNeeded()
        XCTAssertEqual(controller.toggleItem.button?.accessibilityLabel(), "Hide icons".localized)

        // Collapsed spacers are hidden from VoiceOver and restored when expanded.
        let bar = NSStatusBar()
        let spacer = bar.statusItem(withLength: 16)
        defer { bar.removeStatusItem(spacer) }
        StatusBarController.applySpacerLength(0, to: spacer)
        XCTAssertEqual(spacer.length, 0)
        XCTAssertEqual(spacer.button?.isAccessibilityElement(), false)
        StatusBarController.applySpacerLength(16, to: spacer)
        XCTAssertEqual(spacer.length, 16)
        XCTAssertEqual(spacer.button?.isAccessibilityElement(), true)
    }

    func testAccessibilityPermissionChangeRefreshesClickMonitors() {
        Preferences.clickEmptyMenuBarToToggle = true
        Preferences.collapseOnWindowClick = true
        canClickIcons = false
        isAccessibilityMissing = true
        let separatorEngine = SeparatorEngine()
        controller = StatusBarController(environment: environment(engine: separatorEngine))
        let initialMonitors = inputMonitors
        XCTAssertEqual(initialMonitors.count, 2)
        XCTAssertTrue(initialMonitors.allSatisfy { !$0.isStopped })

        canClickIcons = true
        NotificationCenter.default.post(name: .accessibilityPermissionChanged, object: nil)
        XCTAssertEqual(initialMonitors.filter(\.isStopped).count, 2,
                       "fallback click observers must be stopped once Accessibility is granted")
        XCTAssertEqual(inputMonitors.count, initialMonitors.count + 2,
                       "granting Accessibility must replace both click observers regardless of engine or macOS version")
        XCTAssertTrue(inputMonitors.suffix(2).allSatisfy { !$0.isStopped })
    }

    // MARK: Memory

    // Every option that installs a monitor, timer or item, then gone.
    func testTheControllerIsFreed() {
        for key in [UserDefaults.Key.hoverToExpand, UserDefaults.Key.clickEmptyMenuBarToToggle, UserDefaults.Key.scrollMenuBarToToggle,
                    UserDefaults.Key.collapseOnWindowClick, UserDefaults.Key.showHiddenItemsInSeparateBar] {
            Preferences.store.set(true, forKey: key)
        }
        Preferences.store.set(2, forKey: UserDefaults.Key.spacerCount)
        Preferences.store.set(true, forKey: UserDefaults.Key.alwaysHiddenSectionEnabled)
        weak var weakController: StatusBarController?
        weak var weakEngine: FakeEngine?
        autoreleasepool {
            let engine = FakeEngine()
            let controller = StatusBarController(environment: environment(engine: engine))
            weakController = controller
            weakEngine = engine
            engine.state = .collapsed
            controller.expandCollapseIfNeeded()
            postToWorkspace(NSWorkspace.didWakeNotification)
            controller.togglePresentationMode()
            controller.togglePresentationMode()
        }
        XCTAssertNil(weakController)
        XCTAssertNil(weakEngine)
        XCTAssertGreaterThanOrEqual(inputMonitors.count, 4)
        XCTAssertEqual(inputMonitors.filter { !$0.isStopped }.count, 0, "still watching")
    }
}
