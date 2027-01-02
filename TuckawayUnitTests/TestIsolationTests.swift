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

        // The installed copy's settings file can neither be opened for reading nor
        // for writing. In unhosted tests cfprefsd also refuses reading that domain
        // (the hosted app shares its bundle ID, so cfprefsd still serves reads of
        // its own domain while refusing all writes).
        if Bundle.main.bundleIdentifier != "com.brunoalumn.tuckaway" {
            XCTAssertNil(CFPreferencesCopyKeyList("com.brunoalumn.tuckaway" as CFString,
                                                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
        }
        let realPath = SettingsFile("com.brunoalumn.tuckaway").url.path
        let readFD = open(realPath, O_RDONLY)
        let readErrno = errno
        if readFD >= 0 { close(readFD) }
        XCTAssertEqual(readFD, -1, "real settings file must not be readable")
        XCTAssertTrue(readErrno == EPERM || readErrno == ENOENT, "unexpected errno \(readErrno)")
        let writeFD = open(realPath, O_WRONLY | O_CREAT, 0o600)
        let writeErrno = errno
        if writeFD >= 0 { close(writeFD) }
        XCTAssertEqual(writeFD, -1, "real settings file must not be writable")
        XCTAssertEqual(writeErrno, EPERM)
    }

    func testProtectedLibraryPathsCannotBeReadOrWritten() {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]

        // ByHost preferences for Tuckaway can neither be read nor written.
        let byHostPath = library.appendingPathComponent("Preferences/ByHost/com.brunoalumn.tuckaway.test.plist").path
        let byHostReadFD = open(byHostPath, O_RDONLY)
        let byHostReadErrno = errno
        if byHostReadFD >= 0 { close(byHostReadFD) }
        XCTAssertEqual(byHostReadFD, -1, "ByHost settings file must not be readable")
        XCTAssertTrue(byHostReadErrno == EPERM || byHostReadErrno == ENOENT, "unexpected errno \(byHostReadErrno)")
        let byHostWriteFD = open(byHostPath, O_WRONLY | O_CREAT, 0o600)
        let byHostWriteErrno = errno
        if byHostWriteFD >= 0 {
            close(byHostWriteFD)
            unlink(byHostPath)
        }
        XCTAssertEqual(byHostWriteFD, -1, "ByHost settings file must not be writable")
        XCTAssertEqual(byHostWriteErrno, EPERM)

        // The App Store container can neither be read nor written.
        let containerDir = library.appendingPathComponent("Containers/com.brunoalumn.tuckaway")
        let containerFile = containerDir.appendingPathComponent("TuckawayTestMustNotWrite.\(UUID().uuidString)")
        let containerReadFD = open(containerDir.path, O_RDONLY)
        let containerReadErrno = errno
        if containerReadFD >= 0 { close(containerReadFD) }
        XCTAssertEqual(containerReadFD, -1, "container must not be readable")
        XCTAssertTrue(containerReadErrno == EPERM || containerReadErrno == ENOENT, "unexpected errno \(containerReadErrno)")
        let containerFileReadFD = open(containerFile.path, O_RDONLY)
        let containerFileReadErrno = errno
        if containerFileReadFD >= 0 { close(containerFileReadFD) }
        XCTAssertEqual(containerFileReadFD, -1, "container file must not be readable")
        XCTAssertTrue(containerFileReadErrno == EPERM || containerFileReadErrno == ENOENT, "unexpected errno \(containerFileReadErrno)")
        let containerWriteFD = open(containerFile.path, O_WRONLY | O_CREAT, 0o600)
        let containerWriteErrno = errno
        if containerWriteFD >= 0 {
            close(containerWriteFD)
            unlink(containerFile.path)
        }
        XCTAssertEqual(containerWriteFD, -1, "container file must not be writable")
        XCTAssertTrue(containerWriteErrno == EPERM || containerWriteErrno == ENOENT, "unexpected errno \(containerWriteErrno)")
        let containerMkdir = mkdir(containerDir.path, 0o700)
        let containerMkdirErrno = errno
        if containerMkdir == 0 { rmdir(containerDir.path) }
        XCTAssertEqual(containerMkdir, -1, "container directory must not be creatable")
        XCTAssertTrue(containerMkdirErrno == EPERM || containerMkdirErrno == EEXIST || containerMkdirErrno == ENOENT,
                      "unexpected errno \(containerMkdirErrno)")
        if FileManager.default.fileExists(atPath: containerDir.deletingLastPathComponent().path) {
            XCTAssertTrue(containerWriteErrno == EPERM || containerMkdirErrno == EPERM,
                          "expected EPERM on container write (\(containerWriteErrno)) or mkdir (\(containerMkdirErrno))")
        }

        // General ~/Library paths outside the allowed test locations cannot be written.
        let appSupportPath = library.appendingPathComponent("Application Support/TuckawayTestMustNotWrite.\(UUID().uuidString)").path
        let appSupportWriteFD = open(appSupportPath, O_WRONLY | O_CREAT, 0o600)
        let appSupportWriteErrno = errno
        if appSupportWriteFD >= 0 {
            close(appSupportWriteFD)
            unlink(appSupportPath)
        }
        XCTAssertEqual(appSupportWriteFD, -1, "Application Support must not be writable")
        XCTAssertEqual(appSupportWriteErrno, EPERM)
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
        #if HIDDENBAR_NATIVE_VISIBILITY
        let tccutil = Process()
        tccutil.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tccutil.arguments = ["--help"]
        XCTAssertThrowsError(try tccutil.runToEnd(), "tccutil must not run in tests")
        #endif
    }
}
