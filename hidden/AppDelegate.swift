//
//  AppDelegate.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/24/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit
import HotKey
import ServiceManagement

class AppDelegate: NSObject, NSApplicationDelegate{
    
    // Created in applicationDidFinishLaunching, once defaults are registered and
    // migrated: its init reads them, and a duplicate instance must not create
    // status items before it quits.
    private(set) var statusBarController: StatusBarController!

    // Held until the process ends.
    private let instanceLock = SingleInstanceLock.defaultURL.map(SingleInstanceLock.init)

    #if !HIDDENBAR_NATIVE_VISIBILITY
    // Starts a new copy and quits this one. The direct build has a shell wait
    // for this process to end and open the app then; the App Store build asks
    // macOS for a second copy instead. That copy gives up unless it gets the
    // lock, so this one lets go of it first, and takes it back if nothing starts.
    func relaunch(onFailure: @escaping () -> Void) {
        instanceLock?.release()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] app, _ in
            DispatchQueue.main.async {
                // Held elsewhere: a copy did start, whatever the error says.
                if app != nil || self?.instanceLock?.acquire() == .heldElsewhere { return NSApp.terminate(nil) }
                RunLoop.afterMainQueue(onFailure)
            }
        }
    }
    #endif

    var hotKey: SystemShortcut? {
        didSet {
            guard let hotKey = hotKey else { return }

            hotKey.keyDownHandler = { [weak self] in
                self?.statusBarController.toggleFromShortcut()
            }
        }
    }

    var presentationHotKey: SystemShortcut? {
        didSet {
            presentationHotKey?.keyDownHandler = { [weak self] in
                self?.statusBarController.togglePresentationModeFromShortcut()
            }
        }
    }

    var findHotKey: SystemShortcut? {
        didSet {
            findHotKey?.keyDownHandler = { [weak self] in
                self?.statusBarController.showHiddenIconSearch()
            }
        }
    }

    private(set) var profileHotKeys: [SystemShortcut] = []

    private var areHotKeysPaused = false

    // Takes the keys from every app at once, so not in tests: the developer may
    // be typing.
    static var register: (KeyCombo) -> SystemShortcut = TestRun.isActive
        ? { _ in UnregisteredShortcut() }
        : { HotKey(keyCombo: $0) }

    // While a shortcut is recorded, so pressing one of these reaches the
    // recorder (which refuses it) instead of doing its job.
    func pauseHotKeys(_ paused: Bool) {
        areHotKeysPaused = paused
        for hotKey in [hotKey, presentationHotKey, findHotKey].compactMap({ $0 }) + profileHotKeys
        where hotKey.isPaused != paused {
            hotKey.isPaused = paused
        }
    }

    // Rebuilt whenever a profile's shortcut changes or a profile is deleted.
    // Releasing them all first frees the keys before any is registered again.
    func registerProfileHotKeys() {
        profileHotKeys = []
        guard StatusBarController.supportsPresentationMode else { return }
        let profiles = UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles.profiles
        profileHotKeys = Preferences.profileShortcuts.compactMap { name, key in
            guard profiles[name] != nil else { return nil }
            let hotKey = Self.register(KeyCombo(carbonKeyCode: key.keyCode, carbonModifiers: key.carbonFlags))
            hotKey.keyDownHandler = { [weak self] in
                self?.statusBarController.toggleProfileFromShortcut(named: name)
            }
            if areHotKeysPaused { hotKey.isPaused = true }
            return hotKey
        }
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // The tests run inside the app. It must not start for them: it would add a
        // second arrow to the developer's own menu bar and hide icons there.
        guard !TestRun.isActive, ensureSingleInstance() else { return }
        Preferences.migrateFromHiddenBar(defaults: Preferences.store)
        registerDefaultValues()
        #if HIDDENBAR_NATIVE_VISIBILITY
        Updater.resetStaleGrantsAfterSigningChange()
        #endif
        statusBarController = StatusBarController()
        setupAutoStartApp()
        setupHotKey()
        let isFirstLaunch = !Preferences.store.bool(forKey: UserDefaults.Key.hasLaunchedBefore)
        openPreferencesIfNeeded(isFirstLaunch: isFirstLaunch)
        WhatsNewWindowController.showIfNeeded(isFirstLaunch: isFirstLaunch)
        #if HIDDENBAR_NATIVE_VISIBILITY
        Updater.shared.start()
        #endif
    }

    /// Tuckaway is a menu bar utility with no visible window, so launching it a
    /// second time looks like a no-op while silently spawning a duplicate instance.
    /// If another copy is already running, from any folder, activate it and
    /// terminate this one instead. That includes a development build next to the
    /// installed one: they share settings and would both hide icons.
    private func ensureSingleInstance() -> Bool {
        let mayStay = SingleInstance.mayStay(
            acquire: { self.instanceLock?.acquire() ?? .unavailable },
            isAnotherCopyRunning: { !Self.otherCopies().isEmpty },
            pause: { Thread.sleep(forTimeInterval: $0) })
        guard !mayStay else { return true }
        NSLog("Another copy of Tuckaway is running, so this one quits")
        Self.otherCopies().first?.activate(options: [.activateAllWindows])
        NSApp.terminate(nil)
        return false
    }

    static func otherCopies(than current: pid_t = getpid()) -> [NSRunningApplication] {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return [] }
        // A copy that is quitting doesn't count: right after an update the
        // old copy can still be listed for a moment. Nor does one that runs the
        // tests, which is background-only (see TestRun).
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).filter {
            $0.processIdentifier != current && !$0.isTerminated && $0.activationPolicy != .prohibited
                && kill($0.processIdentifier, 0) == 0
        }
    }

    // Settings opens on the very first launch so people can find the app, and
    // afterwards only if they ask for it: logging in and every update relaunch
    // would otherwise pop the window up.
    private func openPreferencesIfNeeded(isFirstLaunch: Bool) {
        Preferences.store.set(true, forKey: UserDefaults.Key.hasLaunchedBefore)
        if Self.opensPreferencesOnLaunch(isFirstLaunch: isFirstLaunch, showPreferencesOnLaunch: Preferences.isShowPreference) {
            Util.showPrefWindow()
        }
    }

    // Cancelled rather than put off: AppKit would wait in a loop of its own, and
    // when Tuckaway quits from a block on the main queue nothing else on that
    // queue would run, so the wait would never end. A logout isn't held up.
    // Asked for again once no alert is open: one can keep the app from quitting,
    // and nothing would ask a third time.
    // The App Store build can't restart apps, and its relaunch wouldn't wait.
    #if HIDDENBAR_NATIVE_VISIBILITY
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let isLogout = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        guard !isLogout, MenuBarAppRestarter.finishAll(then: {
            RunLoop.afterMainQueue { NSApp.terminate(nil) }
        }) else { return .terminateNow }
        return .terminateCancel
    }
    #endif

    // ⌘, in the main menu, which never shows but handles its shortcuts.
    @IBAction func openSettings(_ sender: Any?) {
        Util.showPrefWindow()
    }

    static func opensPreferencesOnLaunch(isFirstLaunch: Bool, showPreferencesOnLaunch: Bool) -> Bool {
        return isFirstLaunch || showPreferencesOnLaunch
    }
    
    func setupAutoStartApp() {
        removeLegacyLauncherLoginItem()
        Util.setUpAutoStart(isAutoStart: Preferences.isAutoStart)
    }

    private func removeLegacyLauncherLoginItem() {
        // Builds before the SMAppService migration registered a helper app in BTM;
        // macOS never garbage-collects that record (TN3111), so deauthorize it once.
        LegacyLoginItemMigration.migrate(defaults: Preferences.store)
    }
    
    // A plain value, separate from the side-effecting `register(defaults:)`
    // call, so the "what are the defaults" behavior is testable without
    // spinning up an AppDelegate (which creates real status bar items).
    static let defaultPreferenceValues: [String: Any] = [
        UserDefaults.Key.isAutoStart: false,
        UserDefaults.Key.isShowPreference: false,
        UserDefaults.Key.isAutoHide: true,
        UserDefaults.Key.autoCollapseOnFocusChange: false,
        UserDefaults.Key.collapseOnWindowClick: false,
        UserDefaults.Key.numberOfSecondForAutoHide: 10.0,
        UserDefaults.Key.areSeparatorsHidden: false,
        UserDefaults.Key.alwaysHiddenSectionEnabled: false,
        UserDefaults.Key.notchOverflowEnabled: true,
        UserDefaults.Key.useTransparentExpandIconEnabled: false,
        UserDefaults.Key.clickEmptyMenuBarToToggle: false,
        UserDefaults.Key.scrollMenuBarToToggle: false,
        UserDefaults.Key.expandWhenExternalDisplayConnected: false,
        UserDefaults.Key.showHiddenItemsInSeparateBar: false,
        UserDefaults.Key.automaticallyChecksForUpdates: true
    ]

    func registerDefaultValues() {
        Preferences.store.register(defaults: AppDelegate.defaultPreferenceValues)
    }
    
    func setupHotKey() {
        if let globalKey = Preferences.globalKey {
            hotKey = Self.register(KeyCombo(carbonKeyCode: globalKey.keyCode, carbonModifiers: globalKey.carbonFlags))
        }
        if StatusBarController.supportsPresentationMode, let presentationKey = Preferences.presentationModeKey {
            presentationHotKey = Self.register(KeyCombo(carbonKeyCode: presentationKey.keyCode, carbonModifiers: presentationKey.carbonFlags))
        }
        if StatusBarController.supportsHiddenIconSearch, let findKey = Preferences.findHiddenIconKey {
            findHotKey = Self.register(KeyCombo(carbonKeyCode: findKey.keyCode, carbonModifiers: findKey.carbonFlags))
        }
        registerProfileHotKeys()
    }
}

protocol SystemShortcut: AnyObject {
    var keyDownHandler: (() -> Void)? { get set }
    var isPaused: Bool { get set }
}

extension HotKey: SystemShortcut {}

final class UnregisteredShortcut: SystemShortcut {
    var keyDownHandler: (() -> Void)?
    var isPaused = false
}
