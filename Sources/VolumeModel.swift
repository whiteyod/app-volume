import AppKit
import CoreAudio
import Combine
import os

private let log = Logger(subsystem: "io.github.whiteyod.appvolume", category: "taps")

struct AppEntry: Identifiable, Equatable {
    let id: String          // bundle ID (or pid:N)
    let name: String
    let icon: NSImage?
    let isPlaying: Bool

    static func == (a: AppEntry, b: AppEntry) -> Bool {
        a.id == b.id && a.name == b.name && a.isPlaying == b.isPlaying && a.icon === b.icon
    }
}

@MainActor
final class VolumeModel: ObservableObject {
    @Published private(set) var apps: [AppEntry] = []
    @Published private(set) var volumes: [String: Float] = [:]
    @Published private(set) var muted: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var outputName = ""
    @Published var outputVolume: Float = 1

    private static let idleSeconds: Double = 8
    /// How long a tap may sit at 100% before it's removed. Removing/creating a tap
    /// briefly interrupts the app's audio, so don't do it while the slider is moving.
    private static let releaseAtFullSeconds: TimeInterval = 3
    private var fullVolumeSince: [String: Date] = [:]
    private var taps: [String: AppTap] = [:]
    private var processGroups: [String: Set<AudioObjectID>] = [:]
    /// Resolving an app (and especially loading its icon) is expensive, so cache it per process.
    private var appCache: [AudioObjectID: (pid: pid_t, app: ResolvedApp)] = [:]
    private var output: OutputDevice?
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    init() {
        volumes = (defaults.dictionary(forKey: "volumes") as? [String: Float]) ?? [:]
        muted = Set(defaults.stringArray(forKey: "muted") ?? [])
        output = OutputDevice.current()
        refresh()

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }

        var address = caAddress(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(systemObject, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.outputDeviceChanged() }
        }

        // Release taps cleanly on quit (the system would also drop them when we exit).
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
    }

    // MARK: Public API

    func volume(for id: String) -> Float { volumes[id] ?? 1 }
    func isMuted(_ id: String) -> Bool { muted.contains(id) }

    func setVolume(_ value: Float, for id: String) {
        volumes[id] = value
        if value > 0 { muted.remove(id) }
        persist()
        apply(id)
    }

    func toggleMute(_ id: String) {
        if muted.contains(id) { muted.remove(id) } else { muted.insert(id) }
        persist()
        apply(id)
    }

    func resetAll() {
        volumes.removeAll()
        muted.removeAll()
        persist()
        for id in Array(taps.keys) { removeTap(id) }
    }

    func setOutputVolume(_ value: Float) {
        outputVolume = value
        output?.setVolume(value)
    }

    func shutdown() {
        for id in Array(taps.keys) { removeTap(id) }
    }

    // MARK: Internals

    private func effectiveGain(_ id: String) -> Float {
        muted.contains(id) ? 0 : volume(for: id)
    }

    private func persist() {
        defaults.set(volumes, forKey: "volumes")
        defaults.set(Array(muted), forKey: "muted")
    }

    private func refresh() {
        let current = OutputDevice.current()
        if current?.uid != output?.uid { output = current; rebuildAllTaps() }
        let name = output?.name ?? "No output"
        if name != outputName { outputName = name }
        if let v = output?.volume, abs(v - outputVolume) > 0.001 { outputVolume = v }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var groups: [String: (app: ResolvedApp, objects: Set<AudioObjectID>, playing: Bool)] = [:]
        let processes = AudioProcess.all().filter { $0.pid != ownPID }
        let alive = Set(processes.map(\.objectID))
        appCache = appCache.filter { alive.contains($0.key) }
        for process in processes {
            let app: ResolvedApp
            if let cached = appCache[process.objectID], cached.pid == process.pid {
                app = cached.app
            } else {
                app = resolveApp(for: process)
                appCache[process.objectID] = (process.pid, app)
            }
            var entry = groups[app.key] ?? (app, [], false)
            entry.objects.insert(process.objectID)
            entry.playing = entry.playing || process.isRunningOutput
            groups[app.key] = entry
        }
        processGroups = groups.mapValues(\.objects)
        let playing = Set(groups.filter { $0.value.playing }.keys)

        // Keep taps in sync with the app's audio processes, and drop them once the app
        // goes quiet so the system "recording audio" indicator turns off.
        for (id, tap) in taps {
            guard let objects = processGroups[id] else { removeTap(id, reason: "app gone"); continue }
            if let since = fullVolumeSince[id], Date().timeIntervalSince(since) > Self.releaseAtFullSeconds {
                removeTap(id, reason: "back at 100%")
            } else if tap.secondsSinceSound > Self.idleSeconds && !playing.contains(id) {
                removeTap(id, reason: "idle")
            } else if objects != tap.processObjects {
                removeTap(id, reason: "process set changed"); apply(id)
            }
        }
        // Apply saved volumes only to apps that are actually playing right now.
        for id in playing where taps[id] == nil && effectiveGain(id) != 1 && errors[id] == nil {
            apply(id)
        }

        let newApps = groups
            .filter { $0.value.playing || taps[$0.key] != nil }
            .map { AppEntry(id: $0.key, name: $0.value.app.name, icon: $0.value.app.icon, isPlaying: $0.value.playing) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if newApps != apps { apps = newApps }   // avoid redrawing the UI every second
    }

    private func apply(_ id: String) {
        let gain = effectiveGain(id)
        if gain == 1 {
            errors[id] = nil
            // Keep the tap running at unity for a moment; refresh() releases it.
            if let tap = taps[id] {
                tap.gain = 1
                if fullVolumeSince[id] == nil { fullVolumeSince[id] = Date() }
            }
            return
        }
        fullVolumeSince[id] = nil
        if let tap = taps[id] { tap.gain = gain; return }
        guard let objects = processGroups[id], !objects.isEmpty, let output else { return }
        let name = apps.first(where: { $0.id == id })?.name ?? id
        do {
            taps[id] = try AppTap(processes: objects, outputUID: output.uid, name: name, gain: gain)
            errors[id] = nil
            log.info("tap started for \(id, privacy: .public)")
        } catch {
            errors[id] = error.localizedDescription
            log.error("tap failed for \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func removeTap(_ id: String, reason: String = "reset") {
        fullVolumeSince[id] = nil
        guard let tap = taps.removeValue(forKey: id) else { return }
        tap.stop()
        log.info("tap stopped for \(id, privacy: .public): \(reason, privacy: .public)")
    }

    private func outputDeviceChanged() {
        output = OutputDevice.current()
        rebuildAllTaps()
        refresh()
    }

    private func rebuildAllTaps() {
        let ids = Array(taps.keys)
        for id in ids { removeTap(id, reason: "output device changed") }
        errors.removeAll()
        for id in ids { apply(id) }
    }
}
