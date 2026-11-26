import CoreAudio
import AudioToolbox
import AppKit

// MARK: - Low-level property helpers

func caAddress(_ selector: AudioObjectPropertySelector,
               _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func caGet<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
              scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T) -> T? {
    var address = caAddress(selector, scope)
    var size = UInt32(MemoryLayout<T>.size)
    var value = initial
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    }
    return status == noErr ? value : nil
}

func caGetString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var address = caAddress(selector)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var value: Unmanaged<CFString>? = nil
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    }
    guard status == noErr, let value else { return nil }
    return value.takeRetainedValue() as String
}

func caGetObjectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                     scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var address = caAddress(selector, scope)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr else { return [] }
    return list
}

let systemObject = AudioObjectID(kAudioObjectSystemObject)

// MARK: - Output device

struct OutputDevice {
    let id: AudioObjectID
    let uid: String
    let name: String

    static func current() -> OutputDevice? {
        guard let id: AudioObjectID = caGet(systemObject, kAudioHardwarePropertyDefaultOutputDevice,
                                            initial: AudioObjectID(kAudioObjectUnknown)),
              id != kAudioObjectUnknown,
              let uid = caGetString(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let name = caGetString(id, kAudioObjectPropertyName) ?? "Output"
        return OutputDevice(id: id, uid: uid, name: name)
    }

    var volume: Float? {
        caGet(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
              scope: kAudioDevicePropertyScopeOutput, initial: Float32(0))
    }

    func setVolume(_ value: Float) {
        var address = caAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        var v = Float32(max(0, min(1, value)))
        AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
    }
}

// MARK: - Audio client processes

struct AudioProcess {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String?
    let isRunningOutput: Bool

    static func all() -> [AudioProcess] {
        caGetObjectList(systemObject, kAudioHardwarePropertyProcessObjectList).compactMap { obj in
            guard let pid: pid_t = caGet(obj, kAudioProcessPropertyPID, initial: pid_t(-1)), pid > 0 else { return nil }
            let running: UInt32 = caGet(obj, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0
            return AudioProcess(objectID: obj, pid: pid,
                                bundleID: caGetString(obj, kAudioProcessPropertyBundleID),
                                isRunningOutput: running != 0)
        }
    }
}

// MARK: - Mapping helper processes (Chrome helpers, WebKit GPU, ...) to their app

private typealias ResponsiblePIDFn = @convention(c) (pid_t) -> pid_t
private let responsiblePIDFn: ResponsiblePIDFn? = {
    guard let handle = dlopen(nil, RTLD_NOW),
          let sym = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(sym, to: ResponsiblePIDFn.self)
}()

struct ResolvedApp {
    let key: String
    let name: String
    let icon: NSImage?
}

func resolveApp(for process: AudioProcess) -> ResolvedApp {
    func make(_ app: NSRunningApplication) -> ResolvedApp {
        ResolvedApp(key: app.bundleIdentifier ?? "pid:\(app.processIdentifier)",
                    name: app.localizedName ?? app.bundleIdentifier ?? "Unknown",
                    icon: app.icon)
    }

    if let app = NSRunningApplication(processIdentifier: process.pid), app.activationPolicy == .regular {
        return make(app)
    }
    if let fn = responsiblePIDFn {
        let owner = fn(process.pid)
        if owner > 0, owner != process.pid,
           let app = NSRunningApplication(processIdentifier: owner), app.activationPolicy == .regular {
            return make(app)
        }
    }
    if let bid = process.bundleID {
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let app = regular
            .filter({ guard let b = $0.bundleIdentifier else { return false }; return bid.hasPrefix(b + ".") })
            .max(by: { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }) {
            return make(app)
        }
    }
    if let app = NSRunningApplication(processIdentifier: process.pid) {
        return make(app)
    }
    let fallback = process.bundleID ?? "pid \(process.pid)"
    return ResolvedApp(key: process.bundleID ?? "pid:\(process.pid)", name: fallback, icon: nil)
}
