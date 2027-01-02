//
//  ViewController.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/24/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import Cocoa
import Carbon
import CoreLocation
import HotKey
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// The General tab. The storyboard scene only provides the (empty) view the
// tab controller displays; the content is the SwiftUI settings view below.
class PreferencesViewController: NSViewController {

    // Replaced by tests: a post to the real one reaches every app.
    static var keyboardLayoutCenter = DistributedNotificationCenter.default()

    private let model = GeneralSettingsModel()
    private var shortcutMonitor: Any?

    public var listening = false {
        didSet {
            model.isRecordingShortcut = listening
            (NSApp.delegate as? AppDelegate)?.pauseHotKeys(listening)
            if listening {
                startShortcutMonitor()
            } else if let shortcutMonitor {
                NSEvent.removeMonitor(shortcutMonitor)
                self.shortcutMonitor = nil
            }
        }
    }

    //MARK: - VC Life cycle
    override func viewDidLoad() {
        super.viewDidLoad()
        model.onRecordShortcut = { [weak self] kind in self?.register(kind) }
        model.onClearShortcut = { [weak self] kind in self?.unregister(kind) }
        model.refreshShortcutTitles()

        preferredContentSize = NSSize(width: 480, height: 560)
        let hostingView = NSHostingView(rootView: GeneralSettingsView(model: model))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: view.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        NotificationCenter.default.addObserver(model, selector: #selector(GeneralSettingsModel.refresh), name: .prefsChanged, object: nil)
        NotificationCenter.default.addObserver(model, selector: #selector(GeneralSettingsModel.refresh), name: .accessibilityPermissionChanged, object: nil)
        NotificationCenter.default.addObserver(model, selector: #selector(GeneralSettingsModel.recheckSetup), name: .locationPermissionChanged, object: nil)
        NotificationCenter.default.addObserver(model, selector: #selector(GeneralSettingsModel.refresh), name: .profileChanged, object: nil)
        // Back from System Settings, where the user may have fixed what it found.
        NotificationCenter.default.addObserver(model, selector: #selector(GeneralSettingsModel.cameBack),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        // Another keyboard layout puts other letters on the shortcuts' keys.
        Self.keyboardLayoutCenter.addObserver(
            model, selector: #selector(GeneralSettingsModel.refreshShortcutTitles),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model.isShown = true
        model.refresh()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.isShown = false
        model.refusedShortcut = nil
    }

    deinit {
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        // Balance the viewDidLoad observers (PRs #335/#346).
        NotificationCenter.default.removeObserver(model)
        Self.keyboardLayoutCenter.removeObserver(model)
        NotificationCenter.default.removeObserver(self)
    }

    static func initWithStoryboard() -> PreferencesViewController {
        let vc = NSStoryboard(name:"Main", bundle: nil).instantiateController(withIdentifier: "prefVC") as! PreferencesViewController
        return vc
    }

    //MARK: - Global shortcut
    // A local monitor captures keyDown and flagsChanged while Settings is key;
    // PreferencesWindowController forwards them as a fallback when no monitor
    // is active (such as in tests).

    var hasActiveShortcutMonitor: Bool {
        shortcutMonitor != nil
    }

    var modelForTesting: GeneralSettingsModel {
        model
    }

    func register(_ kind: ShortcutKind) {
        if listening, model.recordingKind == kind {
            cancelShortcutRecording()
            return
        }
        model.recordingKind = kind
        model.refusedShortcut = nil
        listening = true
    }

    private func startShortcutMonitor() {
        guard shortcutMonitor == nil else { return }
        shortcutMonitor = LiveInput.addLocalMonitor(for: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.listening, self.view.window?.isKeyWindow == true else { return event }
            if event.type == .flagsChanged {
                self.updateModiferFlags(event)
                return event
            }
            if event.keyCode == 53 { // Escape
                self.cancelShortcutRecording()
            } else {
                self.updateGlobalShortcut(event)
            }
            return nil
        }
    }

    func cancelShortcutRecording() {
        listening = false
    }

    // Clear the shortcut and tell AppDelegate to stop listening to the previous keybind.
    private func unregister(_ kind: ShortcutKind) {
        let appDelegate = NSApplication.shared.delegate as! AppDelegate
        listening = false
        model.refusedShortcut = nil
        switch kind {
        case .toggle:
            appDelegate.hotKey = nil
            model.shortcutTitle = nil
            Preferences.globalKey = nil
        case .presentation:
            appDelegate.presentationHotKey = nil
            model.presentationShortcutTitle = nil
            Preferences.presentationModeKey = nil
        case .find:
            appDelegate.findHotKey = nil
            model.findShortcutTitle = nil
            Preferences.findHiddenIconKey = nil
        case .profile(let name):
            Preferences.profileShortcuts[name] = nil
            appDelegate.registerProfileHotKeys()
            model.refreshProfiles()
        }
    }

    // Replaced by tests.
    static var beep = { NSSound.beep() }

    public func updateGlobalShortcut(_ event: NSEvent) {
        self.listening = false

        guard let characters = event.charactersIgnoringModifiers else {return}

        let newGlobalKeybind = GlobalKeybindPreferences(
            function: event.modifierFlags.contains(.function),
            control: event.modifierFlags.contains(.control),
            command: event.modifierFlags.contains(.command),
            shift: event.modifierFlags.contains(.shift),
            option: event.modifierFlags.contains(.option),
            capsLock: event.modifierFlags.contains(.capsLock),
            carbonFlags: event.modifierFlags.carbonFlags,
            characters: characters,
            keyCode: uint32(event.keyCode))

        // Reject unmodified typing without deleting the existing shortcut.
        // Function keys are valid standalone global shortcuts.
        guard newGlobalKeybind.isValidGlobalShortcut else { return Self.beep() }

        // Two of Tuckaway's shortcuts on the same keys: only one would fire.
        if ShortcutKind.conflicts(newGlobalKeybind, recording: model.recordingKind, with: ShortcutKind.saved) {
            Self.beep()
            model.refuseRecording()
            return
        }

        // Release the old hotkey first: registering the same keys again while
        // it's still held can fail, and the shortcut would then be dead.
        let appDelegate = NSApplication.shared.delegate as! AppDelegate
        let combo = KeyCombo(carbonKeyCode: UInt32(event.keyCode), carbonModifiers: event.modifierFlags.carbonFlags)
        switch model.recordingKind {
        case .toggle:
            appDelegate.hotKey = nil
            Preferences.globalKey = newGlobalKeybind
            appDelegate.hotKey = AppDelegate.register(combo)
        case .presentation:
            appDelegate.presentationHotKey = nil
            Preferences.presentationModeKey = newGlobalKeybind
            appDelegate.presentationHotKey = AppDelegate.register(combo)
        case .find:
            appDelegate.findHotKey = nil
            Preferences.findHiddenIconKey = newGlobalKeybind
            appDelegate.findHotKey = AppDelegate.register(combo)
        case .profile(let name):
            // Deleted from the arrow's menu while recording.
            guard UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles.profiles[name] != nil else { return Self.beep() }
            Preferences.profileShortcuts[name] = newGlobalKeybind
            appDelegate.registerProfileHotKeys()
        }
        model.didRecord(newGlobalKeybind)
    }

    // Shows the modifiers held so far while recording.
    public func updateModiferFlags(_ event: NSEvent) {
        let newGlobalKeybind = GlobalKeybindPreferences(
            function: event.modifierFlags.contains(.function),
            control: event.modifierFlags.contains(.control),
            command: event.modifierFlags.contains(.command),
            shift: event.modifierFlags.contains(.shift),
            option: event.modifierFlags.contains(.option),
            capsLock: event.modifierFlags.contains(.capsLock),
            carbonFlags: 0,
            characters: nil,
            keyCode: uint32(event.keyCode))

        model.recordingPreview = newGlobalKeybind.description
    }
}

//MARK: - Model

// Reads straight from Preferences, so a change made elsewhere (the context
// menu's auto-collapse toggle, a failed login-item update) shows up on refresh.
enum ShortcutKind: Equatable {
    case toggle, presentation, find
    case profile(String)

    // Every shortcut Tuckaway has saved, profiles' included. The ones for features
    // this Mac doesn't have aren't registered or shown, so their keys are free.
    static var saved: [(ShortcutKind, GlobalKeybindPreferences)] {
        saved(presentation: StatusBarController.supportsPresentationMode, find: StatusBarController.supportsHiddenIconSearch)
    }

    static func saved(presentation: Bool, find: Bool) -> [(ShortcutKind, GlobalKeybindPreferences)] {
        let fixed: [(ShortcutKind, GlobalKeybindPreferences?)] = [
            (.toggle, Preferences.globalKey), (.presentation, presentation ? Preferences.presentationModeKey : nil),
            (.find, find ? Preferences.findHiddenIconKey : nil),
        ]
        return fixed.compactMap { kind, key in key.map { (kind, $0) } }
            + (presentation ? Preferences.profileShortcuts : [:]).map { (.profile($0.key), $0.value) }
    }

    // Whether `shortcut` is already another one's keys. Re-recording the same
    // shortcut onto its own keys is fine.
    static func conflicts(_ shortcut: GlobalKeybindPreferences, recording: ShortcutKind,
                          with saved: [(ShortcutKind, GlobalKeybindPreferences)]) -> Bool {
        saved.contains { $0.0 != recording && $0.1.isSameCombo(as: shortcut) }
    }
}

// Takes no room; in an alert's window only so that it sees the keys. As its
// accessory, it would move the text aside.
private final class EscapeKeyView: NSView {
    private weak var button: NSButton?

    init(pressing button: NSButton) {
        self.button = button
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Esc, or ⌘. as elsewhere on the Mac. The period takes Shift on a French
        // keyboard, and with ⌘ a Russian one types it only in `characters`.
        let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isPeriod = event.charactersIgnoringModifiers == "." || !keys.contains(.shift) && event.characters == "."
        let cancels = event.keyCode == 53 && keys.isEmpty || isPeriod && keys.subtracting(.shift) == .command
        guard cancels, let button else { return super.performKeyEquivalent(with: event) }
        button.performClick(nil)
        return true
    }
}

extension NSAlert {
    // The answer that can't be undone, and Cancel, which Return gives: a second
    // Return, after choosing with the keyboard, would lose something.
    func addButtons(destructive title: String) {
        let destructive = addButton(withTitle: title)
        let cancel = addButton(withTitle: "Cancel".localized)
        destructive.hasDestructiveAction = true
        destructive.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        // A button has one key, so Esc needs something else to press it.
        window.contentView?.addSubview(EscapeKeyView(pressing: cancel))
    }
}

final class GeneralSettingsModel: ObservableObject {
    @Published var isRecordingShortcut = false {
        didSet { if !isRecordingShortcut { recordingPreview = "" } }
    }
    // Which of the two shortcuts is being recorded.
    @Published var recordingKind = ShortcutKind.toggle
    @Published var recordingPreview = ""
    // Whose recording was just refused, to say why under its button.
    @Published var refusedShortcut: ShortcutKind?
    static var refusedShortcutMessage: String { "Tuckaway already uses this shortcut. Choose another one.".localized }
    @Published var shortcutTitle: String?
    @Published var presentationShortcutTitle: String?
    @Published var findShortcutTitle: String?
    // Profile names in menu order, and each one's shortcut.
    @Published private(set) var profileNames: [String] = []
    @Published private(set) var profileShortcutTitles: [String: String] = [:]
    @Published private(set) var profileApps: [String: [String]] = [:]
    @Published private(set) var profileSchedules: [String: ProfileSchedule] = [:]
    @Published private(set) var profileAppTriggers: [String: String] = [:]
    @Published private(set) var profilePlaces: [String: ProfilePlace] = [:]
    @Published private(set) var activeProfile: String?
    // Why Tuckaway switched to the active profile; nil if it was picked.
    @Published private(set) var activeProfileReason: String?
    private var isActiveBecauseOfApp = false
    // The profile waiting to hear where the Mac is, which can take 30 seconds,
    // and as long as macOS's question about Location isn't answered.
    @Published private(set) var locatingProfile: String?
    @Published private(set) var isAccessibilityPermissionMissing = Util.isAccessibilityPermissionMissing
    @Published private(set) var clockDropsDate = GeneralSettingsModel.readClockDropsDate()
    // "Check Your Setup": what the check found, once the user has run it.
    @Published private(set) var setupIssues: [SetupCheck.Issue]?

    var onRecordShortcut: (ShortcutKind) -> Void = { _ in }
    var onClearShortcut: (ShortcutKind) -> Void = { _ in }

    @objc func refresh() {
        isAccessibilityPermissionMissing = Util.isAccessibilityPermissionMissing
        clockDropsDate = Self.readClockDropsDate()
        refreshProfiles()
        // A permission the user just granted makes an old result misleading.
        recheckSetup()
        objectWillChange.send()
    }

    // An app may have been installed or removed meanwhile, too.
    @objc func cameBack() {
        forgetAppNames()
        objectWillChange.send()
        recheckSetup()
    }

    @objc func recheckSetup() {
        if setupIssues != nil { runSetupCheckAgain() }
    }

    // Whether these settings are on screen. Rechecks go on without them.
    var isShown = true
    private var lastSaidIssues: [SetupCheck.Issue]?

    // Unlike the first time, nobody asked, so only a change is worth saying. And
    // before the icons are read, finding nothing doesn't mean all is well.
    private func runSetupCheckAgain() {
        let before = lastSaidIssues, inputs = setupInputs()
        setupIssues = SetupCheck.issues(inputs)
        guard isShown, let setupIssues, setupIssues != before else { return }
        let known = setupIssues.filter { $0 != .layoutUnread }
        if known != setupIssues, known.isEmpty || known == before?.filter({ $0 != .layoutUnread }) { return }
        lastSaidIssues = setupIssues
        announceSetupIssues()
    }

    func announceSetupIssues() {
        guard let setupIssues else { return }
        VoiceOver.announce(setupIssues.isEmpty ? "Everything looks right.".localized
                           : setupIssues.map(\.explanation).joined(separator: " "))
    }

    // Runs the checks against what the app can see right now. Every input is
    // already in hand or a system query that doesn't block.
    func runSetupCheck() {
        setupIssues = SetupCheck.issues(setupInputs())
        lastSaidIssues = setupIssues
    }

    // Replaced by tests.
    var afterRepair: (@escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: $0) }
    lazy var setupInputs: () -> SetupCheck.Inputs = { [weak self] in
        let controller = self?.statusBarController
        return SetupCheck.Inputs(
            hidingUnavailable: Preferences.didShowMacOS27HideUnavailableNotice
                && !MenuBarEngineFactory.usesNativeVisibility,
            runsNativeHiding: MenuBarEngineFactory.usesNativeVisibility,
            isAccessibilityGranted: AXIsProcessTrusted(),
            usesSeparateBar: Preferences.showHiddenItemsInSeparateBar,
            isScreenRecordingGranted: CGPreflightScreenCaptureAccess(),
            hiddenIconCount: controller?.hiddenIconCountForSetupCheck ?? 0,
            layoutIsReadable: controller?.layoutIsReadableForSetupCheck,
            isArrowOnScreen: controller?.isArrowOnScreenForSetupCheck ?? true,
            isSeparatorMisplaced: controller?.isSeparatorMisplacedForSetupCheck == true,
            didLayoutReadFail: controller?.didLayoutReadFailForSetupCheck == true,
            placesNeedLocation: self?.profilePlaces.isEmpty == false && (controller?.locationAccessDenied == true || controller?.isLocationUnasked == true),
            isLocationUnasked: controller?.isLocationUnasked == true,
            usesMenuBarClicks: Preferences.clickEmptyMenuBarToToggle || Preferences.scrollMenuBarToToggle
                || Preferences.collapseOnWindowClick,
            isLoginItemOff: Preferences.isAutoStart && AutoStart.mayRegisterThisCopy && AutoStart.isTurnedOffByUser()
        )
    }

    // Fixes an issue where the app can do it without a detour.
    func fix(_ issue: SetupCheck.Issue) {
        switch issue {
        case .layoutUnread, .layoutReadFailed:
            break
        case .hidingUnavailable:
            statusBarController?.openMacOS27Notice()
        case .missingAccessibility, .separateBarCannotClick, .menuBarClicksNeedAccess:
            Util.requestAccessibilityPermission()
        case .missingScreenRecording:
            Self.requestScreenRecording()
        case .nothingToHide:
            PreferencesWindowController.shared.show(tab: .items)
        case .arrowOffScreen, .separatorMisplaced:
            statusBarController?.repairArrowPosition()
            // Until macOS has placed the new arrow, nothing looks wrong.
            return afterRepair { [weak self] in self?.recheckSetup() }
        case .missingLocation:
            Self.openLocationSettings()
        case .locationNotAsked:
            // The answer brings the next check.
            statusBarController?.currentLocation { _ in }
        case .loginItemOff:
            SMAppService.openSystemSettingsLoginItems()
        }
        runSetupCheckAgain()
    }

    private static func readClockDropsDate() -> Bool {
        ClockDateSetting.dropsDateWhileCollapsed(hidesWithSeparator: !MenuBarEngineFactory.usesNativeVisibility)
    }

    func didRecord(_ shortcut: GlobalKeybindPreferences) {
        switch recordingKind {
        case .toggle: shortcutTitle = shortcut.description
        case .presentation: presentationShortcutTitle = shortcut.description
        case .find: findShortcutTitle = shortcut.description
        case .profile: refreshProfiles()
        }
        VoiceOver.announce(shortcut.description)
    }

    func refuseRecording() {
        refusedShortcut = recordingKind
        VoiceOver.announce(Self.refusedShortcutMessage)
    }

    @objc func refreshShortcutTitles() {
        shortcutTitle = Preferences.globalKey?.description
        presentationShortcutTitle = Preferences.presentationModeKey?.description
        findShortcutTitle = Preferences.findHiddenIconKey?.description
        refreshProfiles()
    }

    func refreshProfiles() {
        let profiles = StatusBarController.supportsPresentationMode 
            ? UserDefaultsMenuBarProfilesStore(defaults: Preferences.store).profiles : MenuBarProfiles()
        forgetAppNames()
        profileNames = profiles.names
        profileApps = profiles.profiles
        profileSchedules = profiles.schedules
        profileAppTriggers = profiles.appTriggers
        profilePlaces = profiles.places
        activeProfile = profiles.active
        let reason = profiles.active.flatMap(profiles.switchReason(for:))
        activeProfileReason = reason.map(StatusBarController.describe)
        if case .app = reason { isActiveBecauseOfApp = true } else { isActiveBecauseOfApp = false }
        profileShortcutTitles = Preferences.profileShortcuts.mapValues(\.description)
    }

    // Replaced by tests, where the app has none.
    var findController: () -> StatusBarController? = { (NSApp.delegate as? AppDelegate)?.statusBarController }
    private var statusBarController: StatusBarController? { findController() }

    func renameProfile(_ name: String) {
        guard let newName = Self.askForProfileName("Rename this profile".localized, button: "Rename".localized, current: name,
                                                   isTaken: { [weak self] in self?.profileNames.contains($0) == true }),
              newName != name else { return }
        // Deleted meanwhile, from the arrow's menu.
        guard profileNames.contains(name) else { return NSSound.beep() }
        if statusBarController?.renameProfile(name, to: newName) != true {
            return Self.inform(String(format: "A profile named “%@” already exists.".localized, newName))
        }
        didRenameProfile(name, to: newName)
    }

    // Asks again for a name that is empty or taken, instead of losing it. Nil when cancelled.
    static func askForProfileName(_ title: String, detail: String = "", button: String, current: String = "",
                                  isTaken: (String) -> Bool) -> String? {
        var message = detail, typed = current
        while let answer = requestName(title, message, button, typed) {
            typed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if typed.isEmpty {
                message = detail
                NSSound.beep()
            } else if typed != current, isTaken(typed) {
                message = String(format: "A profile named “%@” already exists.".localized, typed)
            } else {
                return typed
            }
        }
        return nil
    }

    // Replaced by tests, as presentAlert is.
    static var requestName: (_ title: String, _ detail: String, _ button: String, _ typed: String) -> String? = { title, detail, button, typed in
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = typed
        field.setAccessibilityLabel(title)
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel".localized)
        alert.window.initialFirstResponder = field
        // From the arrow's menu, another app is in front.
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func didRenameProfile(_ name: String, to newName: String) {
        if locatingProfile == name { locatingProfile = newName }
    }

    func updateProfileToCurrentLayout(_ name: String) {
        statusBarController?.updateProfileToCurrentLayout(name) { [weak self] updated in
            guard !updated else { return }
            // Deleted meanwhile, from the arrow's menu.
            guard self?.profileNames.contains(name) == true else { return NSSound.beep() }
            Self.explainUnreadableLayout()
        }
    }

    // An alert with a checkbox and two time pickers. Turning the checkbox off
    // removes the schedule.
    func scheduleProfile(_ name: String) {
        let current = profileSchedules[name]
        let alert = NSAlert()
        alert.messageText = String(format: "Use “%@” at set times".localized, name)
        let explanation = "Tuckaway switches to this profile when the time starts, and back to the one you were using when it ends. A profile you pick in between stays.".localized
        alert.informativeText = explanation
        let editor = ScheduleEditor(current)
        alert.accessoryView = editor.view
        alert.window.initialFirstResponder = editor.enabled
        alert.addButton(withTitle: "Save".localized)
        alert.addButton(withTitle: "Cancel".localized)
        while alert.runModal() == .alertFirstButtonReturn {
            guard let choice = editor.choice else {
                // It would never start, so ask again.
                NSSound.beep()
                let refusal = "The start and end can’t be the same.".localized
                alert.informativeText = explanation + "\n\n" + refusal
                alert.layout()
                VoiceOver.announce(refusal)
                continue
            }
            // Deleted meanwhile, from the arrow's menu.
            if statusBarController?.setSchedule(choice, forProfile: name) != true { NSSound.beep() }
            return
        }
    }

    // Picks the app whose being open switches to this profile.
    func chooseTriggerApp(_ name: String) {
        let panel = NSOpenPanel()
        panel.message = String(format: "Choose an app. While it's open, Tuckaway uses “%@”.".localized, name)
        panel.prompt = "Choose".localized
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url)?.bundleIdentifier else { return NSSound.beep() }
        if statusBarController?.setAppTrigger(bundle, forProfile: name) != true { NSSound.beep() }
    }

    func clearTriggerApp(_ name: String) {
        statusBarController?.setAppTrigger(nil, forProfile: name)
    }

    static let placeRadii: [Double] = [100, 250, 500, 1000]

    // Saves where the Mac is now as the profile's place, with a distance that
    // still counts as being there.
    func chooseProfilePlace(_ name: String) {
        locatingProfile = name
        locationRequest += 1
        let request = locationRequest
        VoiceOver.announce("Finding your location…".localized)
        findLocation { [weak self] location in
            // Asked again meanwhile, perhaps for another profile: that one answers.
            guard let self, request == self.locationRequest else { return }
            // Waits for an open alert, which may be the one to rename it.
            self.afterMainQueue {
                guard request == self.locationRequest, let name = self.locatingProfile else { return }
                self.locatingProfile = nil
                self.placeFound(name, location)
            }
        }
    }

    private var locationRequest = 0
    // Replaced by tests.
    var afterMainQueue: (@escaping () -> Void) -> Void = RunLoop.afterMainQueue
    lazy var placeFound: (String, CLLocation?) -> Void = { [weak self] in self?.askForPlace($0, at: $1) }
    lazy var findLocation: (@escaping (CLLocation?) -> Void) -> Void = { [weak self] completion in
        guard let controller = self?.statusBarController else { return completion(nil) }
        controller.currentLocation(completion)
    }

    private func askForPlace(_ name: String, at location: CLLocation?) {
        guard let statusBarController else { return }
        guard profileNames.contains(name) else { return NSSound.beep() }
        guard let location else { return self.explainMissingLocation(denied: statusBarController.locationAccessDenied) }
        let alert = NSAlert()
        alert.messageText = String(format: "Use “%@” at this place".localized, name)
        alert.informativeText = "Tuckaway switches to this profile while your Mac is near where it is now, and back to the one you were using when it leaves. A profile you pick in between stays.".localized
        let radius = NSPopUpButton()
        for meters in Self.placeRadii {
            radius.addItem(withTitle: Self.describe(radius: meters))
        }
        let current = self.profilePlaces[name]?.radius ?? 250
        radius.selectItem(at: Self.placeRadii.firstIndex(of: current) ?? 1)
        let label = NSTextField(string: self.profilePlaces[name]?.label ?? "")
        label.placeholderString = "Home, Work…".localized
        let nameLabel = NSTextField(labelWithString: "Name".localized)
        let withinLabel = NSTextField(labelWithString: "Within".localized)
        label.setAccessibilityTitleUIElement(nameLabel)
        radius.setAccessibilityTitleUIElement(withinLabel)
        label.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let grid = NSGridView(views: [
            [nameLabel, label],
            [withinLabel, radius]
        ])
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.columnSpacing = 8
        grid.rowSpacing = 8
        grid.layoutSubtreeIfNeeded()
        let size = grid.fittingSize
        grid.frame = NSRect(x: 0, y: 0, width: max(280, size.width), height: max(60, size.height))
        alert.accessoryView = grid
        alert.window.initialFirstResponder = label
        alert.addButton(withTitle: "Save".localized)
        alert.addButton(withTitle: "Cancel".localized)
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var place = ProfilePlace(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                 radius: Self.placeRadii[max(0, radius.indexOfSelectedItem)])
        let typed = label.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        place.label = typed.isEmpty ? nil : typed
        // It may have been deleted from the arrow's menu meanwhile.
        if !statusBarController.setPlace(place, forProfile: name) { NSSound.beep() }
    }

    func clearProfilePlace(_ name: String) {
        statusBarController?.setPlace(nil, forProfile: name)
    }

    private func explainMissingLocation(denied: Bool) {
        let alert = NSAlert()
        if denied {
            alert.messageText = "Tuckaway can't use your location".localized
            alert.informativeText = "Allow Tuckaway in System Settings › Privacy & Security › Location Services, then try again.".localized
            alert.addButton(withTitle: "Open Settings…".localized)
            alert.addButton(withTitle: "Cancel".localized)
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                Self.openLocationSettings()
            }
        } else {
            alert.messageText = "Your Mac's location couldn't be found".localized
            alert.informativeText = "Check that Location Services is on and Wi-Fi is turned on, then try again.".localized
            alert.addButton(withTitle: "OK".localized)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    static func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    // "250 m", or "820 ft" where that's the custom.
    static func describe(radius meters: Double) -> String {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .naturalScale
        formatter.numberFormatter.maximumFractionDigits = 1
        return formatter.string(from: Measurement(value: meters, unit: UnitLength.meters))
    }

    // A time of day on a fixed date: on the day the clocks go forward, one
    // hour doesn't exist and its times would read an hour later.
    static func date(atMinute minute: Int) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: minute / 60, minute: minute % 60)) ?? Date()
    }

    // Owns the schedule controls so the checkbox target stays alive with the
    // accessory view without retaining ScheduleEditor.
    final class ScheduleEditorView: NSStackView {
        let enabled: NSButton
        let from: NSDatePicker
        let to: NSDatePicker

        init(enabled: NSButton, from: NSDatePicker, to: NSDatePicker, timesRow: NSStackView) {
            self.enabled = enabled
            self.from = from
            self.to = to
            super.init(frame: .zero)
            orientation = .vertical
            alignment = .leading
            addArrangedSubview(enabled)
            addArrangedSubview(timesRow)
            enabled.target = self
            enabled.action = #selector(syncEnabledState)
            syncEnabledState()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        @objc func syncEnabledState() {
            let isEnabled = enabled.state == .on
            from.isEnabled = isEnabled
            to.isEnabled = isEnabled
        }
    }

    // The controls of the schedule question.
    final class ScheduleEditor: NSObject {
        let view: ScheduleEditorView
        var enabled: NSButton { view.enabled }
        var from: NSDatePicker { view.from }
        var to: NSDatePicker { view.to }

        init(_ current: ProfileSchedule?) {
            // On from the start: someone who picks times and saves wants them used.
            let enabled = NSButton(checkboxWithTitle: "Switch automatically".localized, target: nil, action: nil)
            enabled.state = .on
            let from = Self.timePicker(minute: current?.start ?? 9 * 60)
            let to = Self.timePicker(minute: current?.end ?? 17 * 60)
            let fromLabel = NSTextField(labelWithString: "From".localized)
            let toLabel = NSTextField(labelWithString: "To".localized)
            from.setAccessibilityTitleUIElement(fromLabel)
            to.setAccessibilityTitleUIElement(toLabel)
            let times = NSStackView(views: [fromLabel, from, toLabel, to])
            times.spacing = 6
            view = ScheduleEditorView(enabled: enabled, from: from, to: to, timesRow: times)
            super.init()
            view.layoutSubtreeIfNeeded()
            let size = view.fittingSize
            view.frame = NSRect(x: 0, y: 0, width: max(280, size.width), height: max(56, size.height))
        }

        @objc func syncEnabledState() {
            view.syncEnabledState()
        }

        // What to save: `.some(nil)` removes the schedule, and nil is one that
        // would never start.
        var choice: ProfileSchedule?? {
            guard enabled.state == .on else { return .some(nil) }
            return ProfileSchedule.edited(start: Self.minute(of: from), end: Self.minute(of: to)).map { .some($0) }
        }

        private static func timePicker(minute: Int) -> NSDatePicker {
            let picker = NSDatePicker()
            picker.datePickerElements = .hourMinute
            picker.datePickerStyle = .textFieldAndStepper
            picker.dateValue = GeneralSettingsModel.date(atMinute: minute)
            return picker
        }

        private static func minute(of picker: NSDatePicker) -> Int {
            let time = Calendar.current.dateComponents([.hour, .minute], from: picker.dateValue)
            return (time.hour ?? 0) * 60 + (time.minute ?? 0)
        }
    }

    // "9:00 AM – 5:00 PM" in the user's time format.
    static func describe(_ schedule: ProfileSchedule) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let time = { (minute: Int) in formatter.string(from: date(atMinute: minute)) }
        return "\(time(schedule.start)) – \(time(schedule.end))"
    }

    func removeApp(_ bundle: String, fromProfile name: String) {
        statusBarController?.removeApp(bundle, fromProfile: name)
    }

    // Replaced by tests, as presentAlert is.
    static var confirmDeletingProfile: (_ name: String) -> Bool = { name in
        // From the arrow's menu, another app is in front.
        NSApp.activate(ignoringOtherApps: true)
        return deletionAlert(name).runModal() == .alertFirstButtonReturn
    }

    static func deletionAlert(_ name: String) -> NSAlert {
        let confirm = NSAlert()
        confirm.messageText = String(format: "Delete the profile “%@”?".localized, name)
        confirm.addButtons(destructive: "Delete".localized)
        return confirm
    }

    func deleteProfile(_ name: String) {
        guard Self.confirmDeletingProfile(name) else { return }
        statusBarController?.deleteProfile(named: name)
    }

    func appNamesSorted(inProfile name: String) -> [String] {
        namedApps(inProfile: name).map(\.name)
    }

    // Settings asks twice per profile each time it's drawn, and every name is a
    // LaunchServices lookup, so they're kept until the profiles are read again.
    private var namedApps: [String: [(bundle: String, name: String)]] = [:]
    private var appNames: [String: String] = [:]

    private func forgetAppNames() {
        namedApps = [:]
        appNames = [:]
    }

    func name(ofApp bundle: String) -> String {
        if let known = appNames[bundle] { return known }
        let name = lookUpAppName(bundle)
        appNames[bundle] = name
        return name
    }

    // Replaced by tests.
    var lookUpAppName: (String) -> String = GeneralSettingsModel.appName

    // A profile stores bundle IDs; people look for an app by its name.
    func namedApps(inProfile name: String) -> [(bundle: String, name: String)] {
        if let known = namedApps[name] { return known }
        let apps = (profileApps[name] ?? [])
            .map { (bundle: $0, name: self.name(ofApp: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        namedApps[name] = apps
        return apps
    }

    // As Finder shows it, or the bundle ID if the app isn't installed.
    static func appName(_ bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
        return withoutExtension(FileManager.default.displayName(atPath: url.path))
    }

    // Finder shows it when set to show all extensions. Only at the end: the rest
    // may be part of the name.
    static func withoutExtension(_ name: String) -> String {
        name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    // "While Zoom is open · Slack, Calendar and 2 more", or "No apps".
    func summary(ofProfile name: String) -> String {
        let names = appNamesSorted(inProfile: name)
        let apps: String
        if names.isEmpty {
            apps = "No apps".localized
        } else if names.count > 3 {
            apps = String(format: "%@, %@ and %d more".localized, names[0], names[1], names.count - 2)
        } else {
            apps = ListFormatter.localizedString(byJoining: names)
        }
        var parts = locatingProfile == name ? ["Finding your location…".localized] : []
        // Next to its name already while that app is why it's in use.
        if let bundle = profileAppTriggers[name], !(isActiveBecauseOfApp && activeProfile == name) {
            parts.append(String(format: "While %@ is open".localized, self.name(ofApp: bundle)))
        }
        if let schedule = profileSchedules[name] {
            parts.append(Self.describe(schedule))
        }
        if let place = profilePlaces[name] {
            let radius = Self.describe(radius: place.radius)
            parts.append(place.label.map { String(format: "At %@ (within %@)".localized, $0, radius) }
                         ?? String(format: "Within %@ of a place".localized, radius))
        }
        // The dot stays at the end of a line that wraps, not at the start of the next.
        return (parts + [apps]).joined(separator: "\u{00A0}· ")
    }

    // A two-way binding to a preference. Every setter ends by telling SwiftUI the
    // model changed, because the value SwiftUI just wrote may have been adjusted
    // (a login item that failed to register reverts) or rounded (a delay).
    func binding<Value>(_ get: @escaping () -> Value, _ set: @escaping (Value) -> Void) -> Binding<Value> {
        return Binding(get: get, set: { [weak self] value in
            set(value)
            self?.objectWillChange.send()
        })
    }

    var autoStart: Binding<Bool> {
        return binding({ Preferences.isAutoStart }) { wanted in
            Preferences.isAutoStart = wanted
            // On failure the pref reverts; tell the user why instead of swallowing the error.
            if Preferences.isAutoStart != wanted { Util.showLoginItemFailure() }
        }
    }

    var showPreferencesOnLaunch: Binding<Bool> {
        return binding({ Preferences.isShowPreference }) { Preferences.isShowPreference = $0 }
    }

    var autoHide: Binding<Bool> {
        return binding({ Preferences.isAutoHide }) { Preferences.isAutoHide = $0 }
    }

    var showHiddenIconCount: Binding<Bool> {
        return binding({ Preferences.showHiddenIconCount }) { Preferences.showHiddenIconCount = $0 }
    }

    var collapseWhenLocked: Binding<Bool> {
        return binding({ Preferences.collapseWhenLocked }) { Preferences.collapseWhenLocked = $0 }
    }

    var collapseOnWindowClick: Binding<Bool> {
        return binding({ Preferences.collapseOnWindowClick }) {
            Preferences.collapseOnWindowClick = $0
            Self.askForClickAccess(ifOn: $0)
        }
    }

    var autoCollapseOnFocusChange: Binding<Bool> {
        return binding({ Preferences.autoCollapseOnFocusChange }) { Preferences.autoCollapseOnFocusChange = $0 }
    }

    var autoHideDelay: Binding<Int> {
        return binding({ SelectedSecond.secondToPossition(seconds: Preferences.numberOfSecondForAutoHide) }) { index in
            if let seconds = SelectedSecond(rawValue: index)?.toSeconds() {
                Preferences.numberOfSecondForAutoHide = seconds
            }
        }
    }

    var showActiveAppIcon: Binding<Bool> {
        return binding({ Preferences.showActiveAppIcon }) { Preferences.showActiveAppIcon = $0 }
    }

    var hoverToExpand: Binding<Bool> {
        return binding({ Preferences.hoverToExpand }) { Preferences.hoverToExpand = $0 }
    }

    var scrollMenuBarToToggle: Binding<Bool> {
        return binding({ Preferences.scrollMenuBarToToggle }) {
            Preferences.scrollMenuBarToToggle = $0
            Self.askForClickAccess(ifOn: $0)
        }
    }

    var clickEmptyMenuBarToToggle: Binding<Bool> {
        return binding({ Preferences.clickEmptyMenuBarToToggle }) {
            Preferences.clickEmptyMenuBarToToggle = $0
            Self.askForClickAccess(ifOn: $0)
        }
    }

    // These ask Accessibility what is under the pointer. On macOS 27 a notice
    // already asks for it, or nothing hides anyway (App Store build); before,
    // hiding works without, so nothing else would.
    private static func askForClickAccess(ifOn isOn: Bool) {
        guard isOn, !Util.hasRenamedAccessibilityPane, !AXIsProcessTrusted() else { return }
        Util.requestAccessibilityPermission()
    }

    var expandWhenExternalDisplayConnected: Binding<Bool> {
        return binding({ Preferences.expandWhenExternalDisplayConnected }) { Preferences.expandWhenExternalDisplayConnected = $0 }
    }

    var useFullMenuBar: Binding<Bool> {
        return binding({ Preferences.useFullStatusBarOnExpandEnabled }) { Preferences.useFullStatusBarOnExpandEnabled = $0 }
    }

    var alwaysHiddenSection: Binding<Bool> {
        return binding({ Preferences.alwaysHiddenSectionEnabled }) { Preferences.alwaysHiddenSectionEnabled = $0 }
    }

    var notchOverflow: Binding<Bool> {
        return binding({ Preferences.notchOverflowEnabled }) { Preferences.notchOverflowEnabled = $0 }
    }

    var expandIconStyle: Binding<ExpandIconStyle> {
        return binding({ Preferences.expandIconStyle }) { Preferences.expandIconStyle = $0 }
    }

    // Read from the system each time, so a change made in Terminal shows up.
    var iconSpacing: Binding<MenuBarItemSpacing> {
        return binding({ MenuBarItemSpacing.current() }) { MenuBarItemSpacing.apply($0) }
    }

    var revealUpdatedApps: Binding<Bool> {
        return binding({ Preferences.revealUpdatedApps }) { Preferences.revealUpdatedApps = $0 }
    }

    var revealIconsOnActivity: Binding<Bool> {
        return binding({ Preferences.revealIconsOnActivity }) { Preferences.revealIconsOnActivity = $0 }
    }

    var spacerCount: Binding<Int> {
        return binding({ Preferences.spacerCount }) { Preferences.spacerCount = $0 }
    }

    var spacerWidth: Binding<MenuBarSpacers.Width> {
        return binding({ Preferences.spacerWidth }) { Preferences.spacerWidth = $0 }
    }

    var iconSpacingChoices: [MenuBarItemSpacing] {
        MenuBarItemSpacing.current() == .custom ? MenuBarItemSpacing.choices + [.custom] : MenuBarItemSpacing.choices
    }

    @Published private(set) var isRestartingApps = false
    // More than one while an earlier one still waits for an app.
    private var restarters: [MenuBarAppRestarter] = []
    // Replaced by tests, which must not quit anything.
    var makeRestarter: () -> MenuBarAppRestarter = { MenuBarAppRestarter() }
    var isAccessibilityGranted: () -> Bool = { AXIsProcessTrusted() }
    var requestAccessibility: () -> Void = { Util.requestAccessibilityPermission() }
    var readIcons: (@escaping ([MenuBarInventoryItem]) -> Void) -> Void = { AccessibilityMenuBarInventory().snapshot(completion: $0) }

    // Apps read the spacing once, at launch, so this restarts the ones with
    // menu bar icons after asking. Finding them needs Accessibility.
    func restartMenuBarApps() {
        // Before macOS 27 hiding works without it, so nothing has asked for it yet.
        guard isAccessibilityGranted() else { return requestAccessibility() }
        isRestartingApps = true
        readIcons { [weak self] items in
            RunLoop.afterMainQueue { self?.restartApps(owning: items) }
        }
    }

    private func restartApps(owning items: [MenuBarInventoryItem]) {
        let apps = MenuBarAppRestartPlan.apps(owning: items, running: MenuBarAppRestarter.runningApps(),
                                              ownBundleIdentifier: Bundle.main.bundleIdentifier)
        guard !apps.isEmpty else {
            self.isRestartingApps = false
            Self.inform("No other apps have menu bar icons to restart.".localized)
            return
        }
        let confirm = NSAlert()
        confirm.messageText = "Restart apps with menu bar icons?".localized
        confirm.informativeText = String(format: "These apps will quit and reopen so they use the new spacing: %@. An app with unsaved work may ask you first.".localized,
                                         Self.list(apps))
        confirm.addButton(withTitle: "Restart Apps".localized)
        confirm.addButton(withTitle: "Cancel".localized)
        guard confirm.runModal() == .alertFirstButtonReturn else {
            self.isRestartingApps = false
            return
        }
        restart(apps)
    }

    func restart(_ apps: [RestartableApp]) {
        isRestartingApps = true
        restarters.forEach { $0.handOver(apps) }
        restarters.removeAll { !$0.isWaiting }
        let restarter = makeRestarter()
        restarters.append(restarter)
        var isFirstReport = true
        restarter.restart(apps) { [weak self] outcome in
            // A later one may come while another restart is going on.
            if isFirstReport { self?.isRestartingApps = false }
            isFirstReport = false
            if let detail = Self.explain(outcome) {
                Self.inform("Some apps didn’t restart".localized, detail)
            }
        }
    }

    // nil when every app is back.
    static func explain(_ outcome: MenuBarAppRestarter.Outcome) -> String? {
        var lines: [String] = []
        if !outcome.stillOpen.isEmpty {
            lines.append(String(format: "Still open: %@. If they quit in the next two minutes, Tuckaway opens them again.".localized,
                                list(outcome.stillOpen)))
        }
        if !outcome.notReopened.isEmpty {
            lines.append(String(format: "Couldn’t reopen: %@.".localized, list(outcome.notReopened)))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    private static func list(_ apps: [RestartableApp]) -> String {
        ListFormatter.localizedString(byJoining: apps.map(\.name))
    }

    static func inform(_ message: String, _ detail: String = "") {
        presentAlert(message, detail)
    }

    // Replaced by tests, as presentAlert is.
    static var requestScreenRecording: () -> Void = { Util.requestScreenRecordingPermission() }

    // Replaced by tests.
    static var presentAlert: (_ message: String, _ detail: String) -> Void = { message, detail in
        RunLoop.afterMainQueue {
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    static func explainUnreadableLayout() {
        inform("Couldn’t read your menu bar".localized,
               "Tuckaway couldn’t tell which icons are visible, so nothing was saved. Try again in a moment.".localized)
    }

    var automaticallyChecksForUpdates: Binding<Bool> {
        return binding({ Preferences.automaticallyChecksForUpdates }) { Preferences.automaticallyChecksForUpdates = $0 }
    }

    var separateHiddenItemsBar: Binding<Bool> {
        return binding({ Preferences.showHiddenItemsInSeparateBar }) { enabled in
            if enabled && !CGPreflightScreenCaptureAccess() {
                LiveInput.requestScreenCaptureAccess()
            }
            Preferences.showHiddenItemsInSeparateBar = enabled
        }
    }
}

//MARK: - Views

struct GeneralSettingsView: View {
    @ObservedObject var model: GeneralSettingsModel

    // Strings shared with the old storyboard layout, trimmed of the punctuation
    // that only made sense there, so existing translations keep working.
    private static func label(_ key: String) -> String {
        return key.localized.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
    }

    private let autoHideDelays = ["5 seconds", "10 seconds", "15 seconds", "30 seconds", "1 minute"]

    var body: some View {
        Form {
            if model.isAccessibilityPermissionMissing {
                Section { accessibilityNotice }
            }
            Section {
                tutorial
                setupCheck
            }
            if model.clockDropsDate {
                Section { clockDateNotice }
            }

            Section(Self.label("Hiding")) {
                settingsToggle("Auto-collapse", isOn: model.autoHide)
                if model.autoHide.wrappedValue {
                    Picker(Self.label("Automatically hide icon after: "), selection: model.autoHideDelay) {
                        ForEach(autoHideDelays.indices, id: \.self) { index in
                            Text(verbatim: autoHideDelays[index].localized).tag(index)
                        }
                    }
                }
                settingsToggle("Collapse when another app becomes active", isOn: model.autoCollapseOnFocusChange)
                settingsToggle("Collapse when you click into a window", isOn: model.collapseOnWindowClick)
                settingsToggle("Collapse when the Mac locks or sleeps", isOn: model.collapseWhenLocked)
            }

            Section(Self.label("Revealing")) {
                settingsToggle("Expand by hovering over the menu bar", isOn: model.hoverToExpand)
                settingsToggle("Click empty menu bar to show or hide icons", isOn: model.clickEmptyMenuBarToToggle)
                settingsToggle("Scroll on empty menu bar to show or hide icons", isOn: model.scrollMenuBarToToggle)
                settingsToggle("Expand when an external display is connected", isOn: model.expandWhenExternalDisplayConnected)
                if StatusBarController.supportsPresentationMode {
                    settingsToggle("Show the icon of the app you're using", isOn: model.showActiveAppIcon)
                    settingsToggle("Show hidden icons briefly when they change", isOn: model.revealIconsOnActivity)
                    settingsToggle("Show an app's hidden icon for a moment after it updates", isOn: model.revealUpdatedApps)
                }
            }

            Section(Self.label("Shortcuts")) {
                shortcutRow(.toggle, "Show or hide icons")
                if StatusBarController.supportsPresentationMode {
                    shortcutRow(.presentation, "Presentation Mode")
                }
                if StatusBarController.supportsHiddenIconSearch {
                    shortcutRow(.find, "Find Hidden Icon")
                }
            }

            if !model.profileNames.isEmpty {
                Section {
                    ForEach(model.profileNames, id: \.self) { name in
                        LabeledContent {
                            HStack(spacing: 6) {
                                shortcutRecorder(.profile(name), name: name)
                                profileMenu(name)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: name)
                                if model.activeProfile == name {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                    if model.activeProfileReason == nil {
                                        Text(verbatim: "In use".localized)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if model.activeProfile == name, let reason = model.activeProfileReason {
                                caption(reason)
                            }
                            Text(verbatim: model.summary(ofProfile: name))
                                .fixedSize(horizontal: false, vertical: true)
                            refusal(.profile(name))
                        }
                    }
                } header: {
                    Text(verbatim: Self.label("Profiles"))
                } footer: {
                    Text(verbatim: "Press a profile's shortcut to switch to it, and press it again to go back to the arrow.".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(Self.label("Appearance")) {
                Picker(Self.label("Expand icon"), selection: model.expandIconStyle) {
                    ForEach(ExpandIconStyle.allCases, id: \.self) { style in
                        Text(verbatim: style.rawValue.capitalized.localized).tag(style)
                    }
                }
                settingsToggle("Show hidden items in separate bar", isOn: model.separateHiddenItemsBar)
                if StatusBarController.supportsPresentationMode {
                    settingsToggle("Show how many icons are hidden", isOn: model.showHiddenIconCount)
                }
                settingsToggle("Use the full MenuBar on expanding",
                               caption: "While expanded, Tuckaway comes to the front, so the current app's menus leave the menu bar and icons get its whole width. They come back when it collapses.".localized,
                               isOn: model.useFullMenuBar)
                Picker(Self.label("Spacers"), selection: model.spacerCount) {
                    Text(verbatim: "None".localized).tag(0)
                    ForEach(1...MenuBarSpacers.maxCount, id: \.self) { count in
                        Text(verbatim: "\(count)").tag(count)
                    }
                }
                if model.spacerCount.wrappedValue > 0 {
                    Picker(selection: model.spacerWidth) {
                        Text(verbatim: "Narrow".localized).tag(MenuBarSpacers.Width.narrow)
                        Text(verbatim: "Medium".localized).tag(MenuBarSpacers.Width.medium)
                        Text(verbatim: "Wide".localized).tag(MenuBarSpacers.Width.wide)
                    } label: {
                        Text(verbatim: Self.label("Spacer width"))
                        caption("Hold ⌘ and drag a spacer between icons to group them.".localized)
                    }
                }
            }

            if MenuBarItemSpacing.isSupported {
                Section {
                    Picker(selection: model.iconSpacing) {
                        ForEach(model.iconSpacingChoices, id: \.self) { level in
                            Text(verbatim: Self.title(of: level)).tag(level)
                        }
                    } label: {
                        Text(verbatim: Self.label("Menu bar icon spacing"))
                        caption("Changes the space between all menu bar icons, not only Tuckaway's.".localized)
                    }
                    LabeledContent {
                        Button("Restart Menu Bar Apps…".localized) { model.restartMenuBarApps() }
                            .controlSize(.small)
                            .disabled(model.isAccessibilityPermissionMissing || model.isRestartingApps)
                    } label: {
                        caption("Each app uses the new spacing the next time it opens; log out and back in to apply it everywhere.".localized)
                    }
                }
            }

            Section(Self.label("Extra Sections")) {
                settingsToggle("Enable always hidden section",
                               caption: MenuBarEngineFactory.usesNativeVisibility
                                   ? "Place the always-hidden separator to the left of the arrow, then ⌘-drag icons to its left. Option-click the arrow to hide or reveal that section.".localized
                                   : "Place the always-hidden separator to the left of the regular separator, then ⌘-drag icons to its left. Option-click the arrow to hide or reveal that section.".localized,
                               isOn: model.alwaysHiddenSection)
                if NotchOverflowController.hasNotch {
                    settingsToggle("Enable Notch Overflow (right-click ‹ to access hidden icons)",
                                   caption: String(format: "Adds “%@” to the arrow’s menu.".localized, "Show Notch Items".localized),
                                   isOn: model.notchOverflow)
                }
            }

            Section(Self.label("Startup")) {
                settingsToggle("Start Tuckaway when I log in", isOn: model.autoStart)
                settingsToggle("Show preferences on launch", isOn: model.showPreferencesOnLaunch)
            }

            #if HIDDENBAR_NATIVE_VISIBILITY
            if Updater.isSupported {
                Section(Self.label("Updates")) {
                    settingsToggle("Check for updates automatically", isOn: model.automaticallyChecksForUpdates)
                    LabeledContent(String(format: "Version %@".localized, Bundle.main.releaseVersionNumber ?? "")) {
                        Button("Check Now".localized) {
                            Updater.shared.checkForUpdates()
                        }
                        .controlSize(.small)
                    }
                }
            }
            #endif

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Export…".localized) { SettingsBackupFlow().export() }
                            .accessibilityLabel(Text(verbatim: "\("Settings file".localized): \("Export…".localized)"))
                        Button("Import…".localized) { SettingsBackupFlow().importSettings() }
                            .accessibilityLabel(Text(verbatim: "\("Settings file".localized): \("Import…".localized)"))
                    }
                    .controlSize(.small)
                } label: {
                    Text(verbatim: "Settings file".localized)
                    caption("Takes your options, shortcuts and profiles to another Mac.".localized)
                }
            }
        }
        .formStyle(.grouped)
    }

    private static func title(of level: MenuBarItemSpacing) -> String {
        switch level {
        case .standard: return "Default".localized
        case .compact: return "Compact".localized
        case .tight: return "Tight".localized
        case .custom: return "Custom".localized
        }
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func settingsToggle(_ key: String, caption: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(verbatim: Self.label(key))
            if let caption { self.caption(caption) }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private var tutorial: some View {
        VStack(spacing: 8) {
            MenuBarPreview(alwaysHidden: model.alwaysHiddenSection.wrappedValue)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Text(verbatim: MenuBarEngineFactory.usesNativeVisibility
                 ? "Hold ⌘ and drag icons to the left of the arrow to hide them.".localized
                 : Self.label("In your Mac's menu bar, hold ⌘ and drag icons\nbetween sections to configure Tuckaway.").replacingOccurrences(of: "\n", with: " "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    // "Check Your Setup": a button that lists what's wrong, each with the fix
    // that can be done from here.
    private var setupCheck: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(verbatim: "Nothing hides? Check what's missing.".localized)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Check Your Setup".localized) {
                    model.runSetupCheck()
                    model.announceSetupIssues()
                }
                    .controlSize(.small)
            }
            if let issues = model.setupIssues {
                if issues.isEmpty {
                    Text(verbatim: "Everything looks right.".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(issues, id: \.self) { issue in
                    HStack(spacing: 8) {
                        // Not a fault: any app that opens makes the last reading too old.
                        Image(systemName: issue == .layoutUnread ? "info.circle" : "exclamationmark.circle")
                            .foregroundStyle(issue == .layoutUnread ? Color.secondary : .orange)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: issue.explanation)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                            if let hint = Self.hint(of: issue) {
                                Text(verbatim: hint)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        if let title = Self.fixTitle(of: issue) {
                            Button(title) { model.fix(issue) }
                                .controlSize(.small)
                                .accessibilityHint(Text(verbatim: issue.explanation))
                        }
                    }
                }
            }
        }
    }

    // The one thing that fixes what the check found.
    private static func hint(of issue: SetupCheck.Issue) -> String? {
        switch issue {
        case .hidingUnavailable:
            return nil
        case .missingAccessibility, .separateBarCannotClick, .menuBarClicksNeedAccess:
            return "Turn Tuckaway on in System Settings, then come back here.".localized
        case .missingScreenRecording:
            return "Allow it in System Settings, or turn the separate bar off.".localized
        case .nothingToHide:
            return "Hold ⌘ and drag an icon to the left of the arrow.".localized
        case .layoutUnread:
            return "Show and hide your icons with the arrow, then check again.".localized
        case .layoutReadFailed:
            return "Leave full screen if an app is in it, show and hide your icons with the arrow, then check again. If that doesn’t help, reopen Tuckaway.".localized
        case .arrowOffScreen:
            return "Repair puts the arrow back near the right side of the bar.".localized
        case .separatorMisplaced:
            return "Hold ⌘ and drag the separator to the left of the arrow. Repair moves the arrow instead, and hides the icons between them.".localized
        case .missingLocation:
            return "Turn Tuckaway on in Location Services, or stop using the profile at a place.".localized
        case .locationNotAsked:
            return "Allow it when macOS asks, or stop using the profile at a place.".localized
        case .loginItemOff:
            return "Turn Tuckaway on in System Settings, or turn Launch at login off here.".localized
        }
    }

    // Nil where the fix is already a button on screen: the permission notice
    // above has its own Open Settings….
    private static func fixTitle(of issue: SetupCheck.Issue) -> String? {
        switch issue {
        case .hidingUnavailable: return "Learn More".localized
        case .missingAccessibility, .layoutUnread, .layoutReadFailed: return nil
        case .missingScreenRecording, .separateBarCannotClick, .menuBarClicksNeedAccess: return "Open Settings…".localized
        case .nothingToHide: return "Menu Bar Items…".localized
        case .arrowOffScreen, .separatorMisplaced: return "Repair".localized
        case .locationNotAsked: return "Grant Access".localized
        case .missingLocation, .loginItemOff: return "Open Settings…".localized
        }
    }

    private var accessibilityNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: "Tuckaway needs Device Control and Data Access to hide icons.".localized)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Open Settings…".localized) {
                Util.requestAccessibilityPermission()
            }
            .controlSize(.small)
        }
    }

    private var clockDateNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "calendar")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(verbatim: "While icons are hidden, macOS drops the date from the clock because the menu bar looks full. To keep it, set Show Date to Always in Clock Options.".localized)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Clock Options…".localized) {
                ClockDateSetting.openClockSettings()
            }
            .controlSize(.small)
        }
    }

    private func profileMenu(_ name: String) -> some View {
        Menu {
            Button("Rename…".localized) { model.renameProfile(name) }
            Button("Use Current Layout".localized) { model.updateProfileToCurrentLayout(name) }
            Button("Schedule…".localized) { model.scheduleProfile(name) }
            Button("Use While an App Is Open…".localized) { model.chooseTriggerApp(name) }
            if let bundle = model.profileAppTriggers[name] {
                Button(String(format: "Stop Following %@".localized, model.name(ofApp: bundle))) {
                    model.clearTriggerApp(name)
                }
            }
            Button(model.profilePlaces[name] == nil ? "Use at This Place…".localized : "Move Place Here…".localized) {
                model.chooseProfilePlace(name)
            }
            if model.profilePlaces[name] != nil {
                Button("Stop Using at a Place".localized) { model.clearProfilePlace(name) }
            }
            Menu("Remove App".localized) {
                ForEach(model.namedApps(inProfile: name), id: \.bundle) { app in
                    Button(app.name) { model.removeApp(app.bundle, fromProfile: name) }
                }
            }
            .disabled((model.profileApps[name] ?? []).isEmpty)
            Divider()
            Button("Delete Profile…".localized) { model.deleteProfile(name) }
        } label: {
            // The menu takes its label from the picture, which macOS calls "More".
            Image(nsImage: NSImage(systemSymbolName: "ellipsis.circle",
                                   accessibilityDescription: String(format: "Edit %@".localized, name)) ?? NSImage())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(String(format: "Edit %@".localized, name))
        .help("Edit Profile".localized)
    }

    // `name` is the row's, so VoiceOver tells the rows' buttons apart.
    private func shortcutRecorder(_ kind: ShortcutKind, name: String) -> some View {
        let title: String? = {
            switch kind {
            case .toggle: return model.shortcutTitle
            case .presentation: return model.presentationShortcutTitle
            case .find: return model.findShortcutTitle
            case .profile(let name): return model.profileShortcutTitles[name]
            }
        }()
        let isRecording = model.isRecordingShortcut && model.recordingKind == kind
        return shortcutButtons(kind, name: name, title: title, isRecording: isRecording)
    }

    private func shortcutRow(_ kind: ShortcutKind, _ key: String) -> some View {
        LabeledContent {
            shortcutRecorder(kind, name: key.localized)
        } label: {
            Text(verbatim: key.localized)
            refusal(kind)
        }
    }

    // Under the row's name: next to the button it's wider than what's left there.
    @ViewBuilder private func refusal(_ kind: ShortcutKind) -> some View {
        if model.refusedShortcut == kind {
            Text(verbatim: GeneralSettingsModel.refusedShortcutMessage)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shortcutButtons(_ kind: ShortcutKind, name: String, title: String?, isRecording: Bool) -> some View {
        HStack(spacing: 6) {
            if title != nil && !isRecording {
                Button {
                    model.onClearShortcut(kind)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "\(name): \("Clear".localized)"))
                .help("Clear".localized)
            }
            Button {
                model.onRecordShortcut(kind)
            } label: {
                Text(verbatim: shortcutButtonTitle(title: title, isRecording: isRecording))
                    .frame(minWidth: 80)
            }
            .controlSize(.small)
            .accessibilityLabel(Text(verbatim: "\(name): \(shortcutButtonTitle(title: title, isRecording: isRecording))"))
        }
    }

    private func shortcutButtonTitle(title: String?, isRecording: Bool) -> String {
        if isRecording {
            return model.recordingPreview.isEmpty ? "Type Shortcut…".localized : model.recordingPreview
        }
        return title ?? "Set Shortcut".localized
    }
}

// A miniature menu bar: the icons left of the boundary are the hidden section.
// On macOS 27 the arrow is the boundary; before that it is the separator.
private struct MenuBarPreview: View {
    let alwaysHidden: Bool

    private let showsSeparator = !MenuBarEngineFactory.usesNativeVisibility

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            if alwaysHidden {
                section(["cloud", "headphones"], title: GeneralSettingsView.labelAlwaysHidden, style: .secondary)
                onIconRow(icon("seprated_1").foregroundStyle(.secondary))
            }
            section(alwaysHidden ? ["gamecontroller", "battery.100"] : ["cloud", "headphones", "gamecontroller"], title: "Hidden".localized, style: .secondary)
            if showsSeparator {
                onIconRow(icon("seprated"))
            }
            onIconRow(icon("ico_collapse")
                .flipsForRightToLeftLayoutDirection(true)
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 5)))
            section(["wifi", "magnifyingglass", "switch.2"], title: "Visible".localized, style: .primary)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    // Keeps an uncaptioned item on the icons' row, above the section captions.
    private func onIconRow<V: View>(_ content: V) -> some View {
        content.frame(height: 20)
    }

    private func icon(_ name: String) -> some View {
        let image = ["ico_collapse", "seprated", "seprated_1"].contains(name)
            ? Image(name) : Image(systemName: name)
        return image
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }

    private func section<S: ShapeStyle>(_ icons: [String], title: String, style: S) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 9) {
                ForEach(icons, id: \.self) { icon($0) }
            }
            .foregroundStyle(style)
            .frame(height: 20)
            Text(verbatim: title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private extension GeneralSettingsView {
    static var labelAlwaysHidden: String {
        return "⭐️Always Hidden".localized.replacingOccurrences(of: "⭐️", with: "")
    }
}

private extension SetupCheck.Issue {
    // What the check found, in the user's words.
    var explanation: String {
        switch self {
        case .hidingUnavailable:
            return "Menu bar hiding isn't available on macOS 27".localized
        case .missingAccessibility:
            return "Tuckaway can't see your menu bar icons without Device Control and Data Access.".localized
        case .missingScreenRecording:
            return "The separate hidden-items bar needs Screen Recording to capture the icons.".localized
        case .separateBarCannotClick:
            return "The separate hidden-items bar needs Accessibility access to click its icons.".localized
        case .menuBarClicksNeedAccess:
            return "Showing and hiding icons by clicking or scrolling the menu bar, or by clicking into a window, needs Accessibility access.".localized
        case .nothingToHide:
            return "Every icon is on the visible side, so collapsing hides nothing.".localized
        case .layoutUnread:
            return "Tuckaway hasn’t read your menu bar since it last changed, so it can’t tell whether anything hides.".localized
        case .layoutReadFailed:
            return "Tuckaway couldn’t read your menu bar the last time it tried, so your icons can’t be hidden.".localized
        case .arrowOffScreen:
            return "The arrow is off screen, so there is no way to open Tuckaway's menu.".localized
        case .separatorMisplaced:
            return "The separator is on the wrong side of the arrow, so your icons can’t be hidden.".localized
        case .missingLocation, .locationNotAsked:
            return "Profiles set to a place can't switch without Location access.".localized
        case .loginItemOff:
            return "Tuckaway won't open at login: it's turned off in Login Items.".localized
        }
    }
}
