//
//  SettingsBackupFlow.swift
//  Tuckaway
//

import AppKit
import UniformTypeIdentifiers

// Saves and loads SettingsBackup files. Importing relaunches Tuckaway, so
// hotkeys, sections and the login item all start from the imported values.
struct SettingsBackupFlow {
    // All replaced by tests, which must not open panels, change the settings of
    // the copy the developer uses, or relaunch.
    var defaults = UserDefaults.standard
    var chooseDestination = Self.askWhereToSave
    var chooseFile = Self.askWhichFile
    var confirmReplacing = Self.askBeforeReplacing
    var alert: (_ title: String, _ message: String) -> Void = Self.show
    // Whether the login item is now as asked.
    var setAutoStart: (Bool) -> Bool = {
        Preferences.isAutoStart = $0
        return Preferences.isAutoStart == $0
    }
    var explainLoginItem = Util.showLoginItemFailure
    var relaunch = Self.relaunchNow

    func export() {
        guard let url = chooseDestination() else { return }
        do {
            try SettingsBackup.write(SettingsBackup.export(from: defaults), to: url)
        } catch {
            alert("Couldn’t export settings".localized, error.localizedDescription)
        }
    }

    func importSettings() {
        guard let url = chooseFile() else { return }
        let values: [String: Any]
        do {
            values = try SettingsBackup.values(at: url)
        } catch {
            return alert("Couldn’t import settings".localized, Self.explain(error))
        }
        guard confirmReplacing() else { return }

        SettingsBackup.apply(values, to: defaults)
        // Registers or removes the login item too, so it isn't only stored.
        if let autoStart = values[UserDefaults.Key.isAutoStart] as? Bool, !setAutoStart(autoStart) {
            explainLoginItem()
        }
        relaunch()
    }

    static func explain(_ error: Error) -> String {
        switch error {
        case SettingsBackup.ImportError.newerFormat:
            return "This file comes from a newer version of Tuckaway. Update Tuckaway, then try again.".localized
        case SettingsBackup.ImportError.notTuckawaySettings:
            return "This file isn’t a Tuckaway settings file.".localized
        default:
            return error.localizedDescription
        }
    }

    private static func askWhereToSave() -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Tuckaway Settings.plist"
        panel.allowedContentTypes = [.propertyList]
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func askWhichFile() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func askBeforeReplacing() -> Bool {
        replaceAlert().runModal() == .alertFirstButtonReturn
    }

    static func replaceAlert() -> NSAlert {
        let confirm = NSAlert()
        confirm.messageText = "Replace your settings with the imported ones?".localized
        confirm.informativeText = "To be able to go back, export your current settings first. Tuckaway will relaunch to apply the new ones.".localized
        confirm.addButton(withTitle: "Import".localized)
        confirm.addButton(withTitle: "Cancel".localized)
        return confirm
    }

    private static func relaunchNow() {
        #if HIDDENBAR_NATIVE_VISIBILITY
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("TuckawayImport-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        shell.arguments = ["-c", Updater.relaunchScript, "tuckaway-relaunch",
                           String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path,
                           scratch.path, Updater.Tool.open, Updater.Tool.pgrep, "0.5", "1.5"]
        guard (try? shell.run()) != nil else {
            return explainRelaunch()
        }
        NSApp.terminate(nil)
        #else
        guard let delegate = NSApp.delegate as? AppDelegate else { return explainRelaunch() }
        delegate.relaunch(onFailure: explainRelaunch)
        #endif
    }

    private static func explainRelaunch() {
        show("Settings imported".localized, "Quit and reopen Tuckaway to apply them.".localized)
    }

    private static func show(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
