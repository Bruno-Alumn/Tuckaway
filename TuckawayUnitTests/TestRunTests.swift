import XCTest

// The bundle's principal class, which XCTest creates before the first test. The
// other bundle's tests run inside the app, which isolates itself.
@objc(UnitTestBundle)
final class UnitTestBundle: NSObject {
    override init() {
        TestRun.isolate()
        super.init()
    }
}

final class TestRunTests: XCTestCase {
    // Shortcuts and monitors can't be refused by macOS, so these have to stay
    // where the tests switch them off.
    func testOnlyGuardedCodeReachesSettingsAndInput() throws {
        let guarded: [(calls: String, files: Set<String>)] = [
            (#"UserDefaults\.standard|(UserDefaults =|[dD]efaults:|\bfrom:|\bto:) \.standard|NSUserDefaultsController|@AppStorage|standardUserDefaults"#, ["Preferences.swift"]),
            (#"\bHotKey\(|RegisterEventHotKey"#, ["AppDelegate.swift"]),
            (#"add(Global|Local)MonitorForEvents|tapCreate|CGEventTapCreate|AXUIElementPerformAction|CGRequestScreenCaptureAccess|setActivationPolicy"#, ["LiveInput.swift"]),
            (#"\.post\(tap|postToPid|CGWarpMouse|CGAssociateMouse|CGDisplayHideCursor"#, ["LiveInput.swift", "MenuBarItemDragger.swift"]),
            (#"NSAccessibility\.post"#, ["VoiceOver.swift"]),
        ]
        let thisFile = URL(fileURLWithPath: #filePath)
        let project = thisFile.deletingLastPathComponent().deletingLastPathComponent()
        var found = [Set<String>](repeating: [], count: guarded.count)
        for folder in ["hidden", "TuckawayTests", "TuckawayUnitTests"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: project.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where ["swift", "m", "mm"].contains(file.pathExtension) && file.lastPathComponent != thisFile.lastPathComponent {
                let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                    .filter { !$0.drop { $0 == " " || $0 == "\t" }.hasPrefix("//") }.joined(separator: "\n")
                for (index, rule) in guarded.enumerated() where code.range(of: rule.calls, options: .regularExpression) != nil {
                    found[index].insert(file.lastPathComponent)
                }
            }
        }
        XCTAssertEqual(found, guarded.map(\.files))
    }

    func testIsActiveDuringTestRuns() {
        XCTAssertTrue(TestRun.isActive)
    }

    // Spinning the run loop lets AppKit free earlier tests' status items mid-test,
    // which crashes on macOS 15 CI.
    func testNoTestSpinsTheRunLoop() throws {
        let forbidden = #"RunLoop\.(current|main)\.run|\bwait\(for:|\bwaitForExpectations\(|\bCFRunLoopRun"#
        let thisFile = URL(fileURLWithPath: #filePath)
        let project = thisFile.deletingLastPathComponent().deletingLastPathComponent()
        var offenders: [String] = []
        for folder in ["TuckawayTests", "TuckawayUnitTests"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: project.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" && file.lastPathComponent != thisFile.lastPathComponent {
                let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                    .filter { !$0.drop { $0 == " " || $0 == "\t" }.hasPrefix("//") }.joined(separator: "\n")
                if code.range(of: forbidden, options: .regularExpression) != nil {
                    offenders.append(file.lastPathComponent)
                }
            }
        }
        XCTAssertEqual(offenders, [])
    }
}
