import AppKit
import XCTest
@testable import Tuckaway

// The controller's own wiring: which system event leads to which request to
// the engine. The real controller runs on a private status bar with throwaway
// settings, a scripted engine and hand-fired delays, so nothing shows in the
// developer's menu bar and no test waits.
final class StatusBarControllerTests: XCTestCase {
    private final class FakeEngine: MenuBarEngine, PresentationModeProviding, ProfileApplying {
        var state = MenuBarEngineState.expanded {
            didSet {
                if state != oldValue { NotificationCenter.default.post(name: NativeVisibilityEngine.stateDidChange, object: self) }
            }
        }
        // Whether collapses succeed.
        var canCollapse = true
        var collapses = 0
        var expands = 0
        var invalidations = 0
        var alwaysHidden: (enabled: Bool, separatorHidden: Bool)?
        var profile: Set<String>?
        private(set) var isPresenting = false
        // As the native engine does when it has no layout to return to.
        var opensAfterPresenting = false

        let isArrangementValid = true
        let isAlwaysHiddenSeparatorPlaced = true

        func collapse(completion: @escaping (CollapseResult) -> Void) {
            collapses += 1
            state = .calibrating
            state = canCollapse ? .collapsed : .expanded
            completion(canCollapse ? .collapsed : .unavailable)
        }
        func expand() { expands += 1; state = .expanded }
        func updateAlwaysHiddenSection(enabled: Bool, separatorHidden: Bool) { alwaysHidden = (enabled, separatorHidden) }
        func invalidateLayout() { invalidations += 1; state = .expanded }
        func setPresenting(_ presenting: Bool) {
            isPresenting = presenting
            if !presenting && opensAfterPresenting { state = .expanded }
        }
        func setProfile(_ apps: Set<String>?) { profile = apps }
        func readVisibleApps(completion: @escaping ([String]?) -> Void) { completion(nil) }
    }

    private static let suiteName = "TuckawayUnitTests.StatusBarController"
    private static let autosavePrefix = "tuckaway_tests_"

    private var engine: FakeEngine!
    private var controller: StatusBarController!
    private var delays: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    private var autoCollapse: (() -> Void)?
    private var isMouseInMenuBar = false
    private var isMouseButtonDown = false
    private var externalDisplays: Set<CGDirectDisplayID> = []

    override func setUp() {
        super.setUp()
        let defaults = UserDefaults(suiteName: Self.suiteName)!
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults.register(defaults: AppDelegate.defaultPreferenceValues)
        Preferences.store = defaults
        engine = FakeEngine()
    }

    override func tearDown() {
        controller = nil
        engine = nil
        delays = []
        autoCollapse = nil
        Preferences.store.removePersistentDomain(forName: Self.suiteName)
        Preferences.store = .standard
        // AppKit keeps item positions in the app's own settings, which this
        // process shares with the installed copy.
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(Self.autosavePrefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    private func environment(engine: FakeEngine) -> StatusBarEnvironment {
        var environment = StatusBarEnvironment()
        environment.statusBar = NSStatusBar()
        environment.autosavePrefix = Self.autosavePrefix
        environment.makeEngine = { _ in engine }
        environment.after = { [unowned self] delay, work in
            // The tests' clicks are never too close together.
            if delay == StatusBarController.rapidClickDelay { return work.perform() }
            delays.append((delay, work))
        }
        environment.autoCollapseTimer = { [unowned self] delay, fire in
            autoCollapse = fire
            return Timer(timeInterval: delay, repeats: false) { _ in }
        }
        environment.isMouseInMenuBar = { [unowned self] in isMouseInMenuBar }
        environment.isMouseButtonDown = { [unowned self] in isMouseButtonDown }
        environment.externalDisplays = { [unowned self] in externalDisplays }
        environment.isAccessibilityMissing = { false }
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
        controller.togglePresentationMode()
        XCTAssertFalse(engine.isPresenting)
    }

    // MARK: VoiceOver

    func testTheArrowOffersTheMenusEntriesToVoiceOver() {
        launch()
        let names = controller.toggleItem.button?.accessibilityCustomActions()?.map(\.name) ?? []
        XCTAssertTrue(names.contains("Settings…".localized))
        XCTAssertTrue(names.contains("Quit Tuckaway".localized))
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
    }
}
