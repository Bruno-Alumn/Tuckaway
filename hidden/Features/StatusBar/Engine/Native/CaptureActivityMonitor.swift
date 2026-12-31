//
//  CaptureActivityMonitor.swift
//  Hidden Bar
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import CoreAudio
import CoreMediaIO
import Darwin
import Foundation

// Whether any app is recording from a microphone or using a camera. macOS 27
// runs every native visibility restriction in assessment mode, which also hides
// the menu-bar capsule naming the app that records (#437), so
// NativeVisibilityEngine holds no restriction while this is active.
protocol CaptureActivityMonitoring: AnyObject {
    var isActive: Bool { get }

    // Called on the main queue whenever isActive may have changed.
    var onChange: (() -> Void)? { get set }
}

#if HIDDENBAR_NATIVE_VISIBILITY
// What the monitor asks the sound and camera services. Objects and selectors are
// plain numbers in both. Tests bring their own.
protocol CaptureHardware: AnyObject {
    // On a background thread, with the selectors that changed.
    var onChange: (([UInt32]) -> Void)? { get set }
    func objects(_ kind: CaptureKind) -> [UInt32]
    func isCapturing(_ object: UInt32, _ kind: CaptureKind) -> Bool
    func setListening(_ listening: Bool, to selector: UInt32, of object: UInt32, _ kind: CaptureKind)
}

enum CaptureKind: CaseIterable {
    case microphone, camera

    var systemObject: UInt32 {
        switch self {
        case .microphone: return UInt32(kAudioObjectSystemObject)
        case .camera: return UInt32(kCMIOObjectSystemObject)
        }
    }

    var list: UInt32 {
        switch self {
        case .microphone: return kAudioHardwarePropertyProcessObjectList
        case .camera: return UInt32(kCMIOHardwarePropertyDevices)
        }
    }

    var running: UInt32 {
        switch self {
        case .microphone: return kAudioProcessPropertyIsRunningInput
        case .camera: return UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)
        }
    }

    // Told when the service starts over. CoreMediaIO has no such notice.
    var restart: UInt32? {
        self == .microphone ? kAudioHardwarePropertyServiceRestarted : nil
    }
}

// Reads the same public state the recording indicators reflect, for every
// process, without the microphone or camera permission:
// - microphone: each audio process object's "is running input" (macOS 14.2+).
//   Device-level "running somewhere" would also fire for a headset that is
//   only playing audio.
// - camera: each camera device's "running somewhere".
// Screen recording has no public equivalent, so it is not covered.
final class CaptureActivityMonitor: CaptureActivityMonitoring {
    var onChange: (() -> Void)?

    private let hardware: CaptureHardware
    private var tracked: [CaptureKind: [UInt32]] = [:]

    init(hardware: CaptureHardware = SystemCaptureHardware(),
         onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.hardware = hardware
        // onChange is promised on the main queue.
        hardware.onChange = { [weak self] selectors in
            let route = Self.route(selectors)
            onMain { self?.handle(route) }
        }
        for kind in CaptureKind.allCases {
            listenToSystem(true, kind)
            track(kind)
        }
    }

    deinit {
        for kind in CaptureKind.allCases {
            stopTracking(kind)
            listenToSystem(false, kind)
        }
    }

    enum ListenerRoute: Equatable {
        case listChanged, stateChanged, serviceRestarted
    }

    // The system objects carry only the list and restart listeners and each
    // process or camera only its running-state listener; the selector says which
    // fired.
    static func route(_ selectors: [UInt32]) -> ListenerRoute {
        if selectors.contains(where: { selector in CaptureKind.allCases.contains { $0.restart == selector } }) { return .serviceRestarted }
        return selectors.contains(where: { selector in CaptureKind.allCases.contains { $0.list == selector } }) ? .listChanged : .stateChanged
    }

    private func handle(_ route: ListenerRoute) {
        switch route {
        case .stateChanged: break
        case .listChanged: CaptureKind.allCases.forEach(track)
        case .serviceRestarted: listenAgain()
        }
        onChange?()
    }

    // The sound service crashed or was restarted, as installing an audio driver
    // does. Its listeners are gone, and an old number may now mean another
    // process, so comparing lists isn't enough: a call would go unnoticed and its
    // recording indicator stay hidden. Removing first keeps any that did survive
    // from being counted twice.
    private func listenAgain() {
        for kind in CaptureKind.allCases where kind.restart != nil {
            stopTracking(kind)
            listenToSystem(false, kind)
            listenToSystem(true, kind)
            track(kind)
        }
    }

    var isActive: Bool {
        CaptureKind.allCases.contains { kind in
            tracked[kind, default: []].contains { hardware.isCapturing($0, kind) }
        }
    }

    private func listenToSystem(_ listening: Bool, _ kind: CaptureKind) {
        for selector in [kind.list, kind.restart].compactMap({ $0 }) {
            hardware.setListening(listening, to: selector, of: kind.systemObject, kind)
        }
    }

    // Registers only on objects that are new since the last call and drops the
    // ones that are gone. Re-registering on every object each time piled up
    // listeners until the main thread did nothing else (2.0.0 and earlier).
    private func track(_ kind: CaptureKind) {
        let change = Self.diff(old: tracked[kind, default: []], new: hardware.objects(kind))
        change.removed.forEach { hardware.setListening(false, to: kind.running, of: $0, kind) }
        change.added.forEach { hardware.setListening(true, to: kind.running, of: $0, kind) }
        tracked[kind] = change.current
    }

    // Removing from an object that has already gone away fails harmlessly.
    private func stopTracking(_ kind: CaptureKind) {
        tracked[kind, default: []].forEach { hardware.setListening(false, to: kind.running, of: $0, kind) }
        tracked[kind] = []
    }

    struct ObjectChange<ID: Hashable> {
        var added: [ID]
        var removed: [ID]
        var current: [ID]
    }

    // Duplicates in the new list are registered once.
    static func diff<ID: Hashable>(old: [ID], new: [ID]) -> ObjectChange<ID> {
        var seen = Set<ID>()
        let current = new.filter { seen.insert($0).inserted }
        let before = Set(old)
        return ObjectChange(added: current.filter { !before.contains($0) },
                            removed: old.filter { !seen.contains($0) },
                            current: current)
    }

    // CoreSpeech keeps an input stream open for speech recognition even when no
    // recording indicator is shown. Treating it as active capture would disable
    // hiding permanently on systems where the listener is enabled.
    static func isAlwaysOnSpeechListener(path: String) -> Bool {
        return path == "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd"
    }
}

final class SystemCaptureHardware: CaptureHardware {
    var onChange: (([UInt32]) -> Void)? {
        get { box.onChange }
        set { box.onChange = newValue }
    }

    // Registered through the function-pointer APIs: CoreAudio and CoreMediaIO
    // remove a block listener only when given the same block, and Swift wraps a
    // stored closure in a new block on every call, so the block variants never
    // removed anything. A static procedure and this context always match.
    private let context: UnsafeMutableRawPointer
    private let box = ListenerContext()

    // Set on the main thread and read on the services' own.
    private final class ListenerContext {
        private let lock = NSLock()
        private var stored: (([UInt32]) -> Void)?
        var onChange: (([UInt32]) -> Void)? {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); defer { lock.unlock() }; stored = newValue }
        }
    }

    init() {
        context = Unmanaged.passRetained(box).toOpaque()
    }

    deinit {
        box.onChange = nil
        // A callback may already be running on a HAL thread; free the context
        // only once it has had time to finish.
        let context = self.context
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            Unmanaged<ListenerContext>.fromOpaque(context).release()
        }
    }

    private static let audioListener: AudioObjectPropertyListenerProc = { _, count, addresses, data in
        deliver(UnsafeBufferPointer(start: addresses, count: Int(count)).map(\.mSelector), to: data)
        return noErr
    }

    private static let cameraListener: CMIOObjectPropertyListenerProc = { _, count, addresses, data in
        deliver(UnsafeBufferPointer(start: addresses, count: Int(count)).map(\.mSelector), to: data)
        return noErr
    }

    private static func deliver(_ selectors: [UInt32], to data: UnsafeMutableRawPointer?) {
        guard let data else { return }
        Unmanaged<ListenerContext>.fromOpaque(data).takeUnretainedValue().onChange?(selectors)
    }

    func setListening(_ listening: Bool, to selector: UInt32, of object: UInt32, _ kind: CaptureKind) {
        switch kind {
        case .microphone:
            guard #available(macOS 14.2, *) else { return }
            var address = Self.audioAddress(selector)
            if listening {
                AudioObjectAddPropertyListener(object, &address, Self.audioListener, context)
            } else {
                AudioObjectRemovePropertyListener(object, &address, Self.audioListener, context)
            }
        case .camera:
            var address = Self.cameraAddress(CMIOObjectPropertySelector(selector))
            if listening {
                CMIOObjectAddPropertyListener(object, &address, Self.cameraListener, context)
            } else {
                CMIOObjectRemovePropertyListener(object, &address, Self.cameraListener, context)
            }
        }
    }

    func objects(_ kind: CaptureKind) -> [UInt32] {
        switch kind {
        case .microphone:
            guard #available(macOS 14.2, *) else { return [] }
            return Self.audioObjects(kind.list)
        case .camera:
            return Self.cameraObjects()
        }
    }

    func isCapturing(_ object: UInt32, _ kind: CaptureKind) -> Bool {
        switch kind {
        case .microphone: return Self.audioFlag(kind.running, of: object) && !Self.isAlwaysOnSpeechListener(object)
        case .camera: return Self.cameraIsRunning(object)
        }
    }

    // MARK: - CoreAudio

    private static func audioAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        return AudioObjectPropertyAddress(mSelector: selector,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    }

    private static func audioObjects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = audioAddress(selector)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func audioFlag(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> Bool {
        var address = audioAddress(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func isAlwaysOnSpeechListener(_ object: AudioObjectID) -> Bool {
        var address = audioAddress(kAudioProcessPropertyPID)
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &pid) == noErr else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return CaptureActivityMonitor.isAlwaysOnSpeechListener(path: String(cString: path))
    }

    // MARK: - CoreMediaIO

    private static func cameraAddress(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        return CMIOObjectPropertyAddress(mSelector: selector,
                                         mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                         mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func cameraObjects() -> [CMIOObjectID] {
        var address = cameraAddress(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func cameraIsRunning(_ camera: CMIOObjectID) -> Bool {
        var address = cameraAddress(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var value: UInt32 = 0
        var used: UInt32 = 0
        return CMIOObjectGetPropertyData(camera, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value) == noErr
            && value != 0
    }
}
#endif
