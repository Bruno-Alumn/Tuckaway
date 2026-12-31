//
//  SettingsBackupFlow.swift
//  Tuckaway
//

import AppKit
import UniformTypeIdentifiers

// Saves and loads SettingsBackup files. Importing relaunches Tuckaway, so
// hotkeys, sections and the login item all start from the imported values.
enum SettingsBackupFlow {
    static func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Tuckaway Settings.plist"
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsBackup.write(SettingsBackup.export(from: .standard), to: url)
        } catch {
            alert("Couldn’t export settings".localized, error.localizedDescription)
        }
    }

    static func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return alert("Couldn’t import settings".localized, error.localizedDescription)
        }
        let values: [String: Any]
        do {
            values = try SettingsBackup.importable(SettingsBackup.values(from: data))
        } catch SettingsBackup.ImportError.newerFormat {
            return alert("Couldn’t import settings".localized,
                         "This file comes from a newer version of Tuckaway. Update Tuckaway, then try again.".localized)
        } catch {
            return alert("Couldn’t import settings".localized, "This file isn’t a Tuckaway settings file.".localized)
        }

        let confirm = NSAlert()
        confirm.messageText = "Replace your settings with the imported ones?".localized
        confirm.informativeText = "Tuckaway will relaunch to apply them.".localized
        confirm.addButton(withTitle: "Import".localized)
        confirm.addButton(withTitle: "Cancel".localized)
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        SettingsBackup.apply(values, to: .standard)
        // Goes through the setter, which registers or removes the login item.
        if let autoStart = values[UserDefaults.Key.isAutoStart] as? Bool {
            Preferences.isAutoStart = autoStart
            if Preferences.isAutoStart != autoStart { Util.showLoginItemFailure() }
        }
        relaunch()
    }

    private static func relaunch() {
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
        alert("Settings imported".localized, "Quit and reopen Tuckaway to apply them.".localized)
    }

    private static func alert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
