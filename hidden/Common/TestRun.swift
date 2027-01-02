//
//  TestRun.swift
//  Tuckaway
//

import Foundation

// The tests run on the developer's own Mac, and most of them inside the app,
// whose bundle ID, and so settings, are also the installed copy's. Once they left
// a shortcut of theirs there, and ⌘A stopped working in every app.
enum TestRun {
    static var isActive: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        #else
        return false
        #endif
    }

    #if DEBUG
    // Has macOS refuse, for the rest of this process and those it starts, what
    // would reach past the tests. Code alone can't promise that: a test can
    // forget its own store, and AppKit saves the places of menu bar items by itself.
    // Refusing only the settings isn't enough, a process can write their files too.
    static func isolate() {
        _ = isolated
    }

    private static let isolated: Void = {
        // Background-only, once AppKit registers the app with macOS. An installed
        // copy opens the menu bar for a moment when any other kind of app starts,
        // to find its icon, and this one can't come to the front.
        let info = Bundle.main.value(forKey: "infoDictionary") as? NSMutableDictionary
        info?["LSUIElement"] = nil
        info?["LSBackgroundOnly"] = true

        typealias Apply = @convention(c) (UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32
        var problem: UnsafeMutablePointer<CChar>?
        // By name, since Swift can't call it. The handle is RTLD_DEFAULT.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init"),
              unsafeBitCast(symbol, to: Apply.self)(rules, 0, &problem) == 0
        else {
            // Not one test without it.
            let reason = problem.map { String(cString: $0) } ?? "no sandbox_init"
            FileHandle.standardError.write(Data("Tests stopped: this process can't be isolated: \(reason)\n".utf8))
            exit(1)
        }
    }()

    private static let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].path

    #if HIDDENBAR_NATIVE_VISIBILITY
    private static let directOnlyRules = """
        ; Don't reset the installed copy's TCC grants (only the direct build has the updater).
        (deny process-exec (literal "/usr/bin/tccutil"))
        """
    #else
    private static let directOnlyRules = ""
    #endif

    private static let rules = """
        (version 1)
        (allow default)
        ; Settings, but for the tests' own (TestDefaults.prefix).
        (deny user-preference-write)
        (allow user-preference-write (preference-domain-prefix "TuckawayUnitTests."))
        (deny user-preference-read (preference-domain "com.brunoalumn.tuckaway"))
        (deny file-read* (regex #"/Library/Preferences/(ByHost/)?com\\.brunoalumn\\.tuckaway\\."))
        (deny file-read* (subpath "\(library)/Containers/com.brunoalumn.tuckaway"))
        (deny file-write* (subpath "\(library)"))
        (allow file-write* (subpath "\(library)/Developer"))
        (allow file-write* (regex #"/Library/Preferences/TuckawayUnitTests\\."))
        ; Keys and clicks made for the user, and apps opened or quit for them.
        (deny hid-control)
        (deny lsopen)
        (deny appleevent-send)
        \(directOnlyRules)
        ; The menu bar's own process, which hides icons, the alert sound, the prompt
        ; for Accessibility, Location Services, and login items.
        (deny mach-lookup
            (global-name "com.apple.MenuBarAgent.systemservices")
            (global-name "com.apple.audio.SystemSoundServer-OSX")
            (global-name "com.apple.universalaccessAuthWarn")
            (global-name-prefix "com.apple.locationd.")
            (global-name "com.apple.CoreLocation.agent")
            (global-name "com.apple.xpc.smd")
            (global-name "com.apple.xpc.loginitemregisterd")
            (global-name-prefix "com.apple.backgroundtaskmanagement"))
        """
    #endif
}
