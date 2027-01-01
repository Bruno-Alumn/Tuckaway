import XCTest

#if !DEBUG
#error("TestRun only isolates debug builds")
#endif

// What macOS refuses this process, in both test bundles (see TestRun).
final class TestIsolationTests: XCTestCase {
    func testOnlyTheTestsOwnSettingsCanBeWritten() throws {
        let own = TestDefaults("Isolation"), name = "org.example.tuckaway-tests-must-not-write.\(UUID().uuidString)"
        let other = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            own.remove()
            other.removePersistentDomain(forName: name)
        }
        for defaults in [own.defaults, other] {
            defaults.set(1, forKey: "key")
            defaults.synchronize()
        }
        XCTAssertEqual(try SettingsFile(own.suiteName).keys(), ["key"])
        XCTAssertEqual(try SettingsFile(name).keys(), [])
        let file = SettingsFile(name).url
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try Data("x".utf8).write(to: file))
    }

    func testTheDevelopersMacIsOutOfReach() throws {
        typealias Check = @convention(c) (pid_t, UnsafePointer<CChar>, Int32) -> Int32
        typealias LookUp = @convention(c) (mach_port_t, UnsafePointer<CChar>, UnsafeMutablePointer<mach_port_t>) -> kern_return_t
        func function(_ name: String) throws -> UnsafeMutableRawPointer {
            try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), name), name)
        }
        let check = unsafeBitCast(try function("sandbox_check"), to: Check.self)
        for operation in ["hid-control", "lsopen", "appleevent-send"] {
            XCTAssertEqual(check(getpid(), operation, 0), 1, operation)
        }
        let lookUp = unsafeBitCast(try function("bootstrap_look_up"), to: LookUp.self)
        for service in ["com.apple.MenuBarAgent.systemservices", "com.apple.audio.SystemSoundServer-OSX",
                        "com.apple.universalaccessAuthWarn", "com.apple.locationd.desktop.registration", "com.apple.CoreLocation.agent",
                        "com.apple.xpc.smd", "com.apple.xpc.loginitemregisterd", "com.apple.backgroundtaskmanagement"] {
            var port = mach_port_t()
            // BOOTSTRAP_NOT_PRIVILEGED. One this macOS doesn't have would be 1102.
            XCTAssertEqual(lookUp(bootstrap_port, service, &port), 1100, service)
        }
    }
}
