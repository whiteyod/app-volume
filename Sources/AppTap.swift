import CoreAudio
import AudioToolbox
import Foundation

/// Captures the audio of a set of processes with a Core Audio process tap (which mutes
/// the original), applies a gain, and plays the result to the output device through a
/// private aggregate device.
final class AppTap {
    enum TapError: LocalizedError {
        case status(String, OSStatus)
        var errorDescription: String? {
            switch self { case let .status(what, s): return "\(what) failed (\(s))" }
        }
    }

    let processObjects: Set<AudioObjectID>
    let outputUID: String

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let targetGain: UnsafeMutablePointer<Float32>
    private let lastSound: UnsafeMutablePointer<Double>
    private let queue = DispatchQueue(label: "app-volume.io", qos: .userInteractive)

    var gain: Float {
        get { targetGain.pointee }
        set { targetGain.pointee = Float32(max(0, newValue)) }
    }

    init(processes: Set<AudioObjectID>, outputUID: String, name: String, gain: Float) throws {
        self.processObjects = processes
        self.outputUID = outputUID
        targetGain = .allocate(capacity: 1)
        targetGain.initialize(to: gain)
        lastSound = .allocate(capacity: 1)
        lastSound.initialize(to: CFAbsoluteTimeGetCurrent())
        do { try start(name: name) } catch { stop(); throw error }
    }

    deinit {
        stop()
        targetGain.deallocate()
        lastSound.deallocate()
    }

    /// Seconds since the tapped app last produced non-silent audio.
    var secondsSinceSound: Double { CFAbsoluteTimeGetCurrent() - lastSound.pointee }

    private func start(name: String) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: Array(processObjects))
        description.uuid = UUID()
        description.name = "App Volume \(name)"
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true

        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw TapError.status("Creating audio tap", status) }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "App Volume \(name)",
            kAudioAggregateDeviceUIDKey: "app-volume-\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr else { throw TapError.status("Creating aggregate device", status) }

        let target = targetGain
        let soundStamp = lastSound
        var current: Float32 = target.pointee

        status = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, inInput, _, outOutput, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInput))
            let outputs = UnsafeMutableAudioBufferListPointer(outOutput)
            let goal = target.pointee

            // Tap stream comes after any input streams of the real device, so use the last one.
            guard let input = inputs.last, let inData = input.mData, input.mNumberChannels > 0 else {
                for out in outputs { if let d = out.mData { memset(d, 0, Int(out.mDataByteSize)) } }
                return
            }
            let inCh = Int(input.mNumberChannels)
            let inFrames = Int(input.mDataByteSize) / (MemoryLayout<Float32>.size * inCh)
            let src = inData.assumingMemoryBound(to: Float32.self)
            for i in 0..<(inFrames * inCh) where abs(src[i]) > 0.00001 {
                soundStamp.pointee = CFAbsoluteTimeGetCurrent()
                break
            }

            var channelBase = 0
            var endGain = current
            for out in outputs {
                guard let outData = out.mData, out.mNumberChannels > 0 else { continue }
                let outCh = Int(out.mNumberChannels)
                let frames = Int(out.mDataByteSize) / (MemoryLayout<Float32>.size * outCh)
                let dst = outData.assumingMemoryBound(to: Float32.self)
                let step = frames > 0 ? (goal - current) / Float32(frames) : 0
                var g = current
                for f in 0..<frames {
                    g += step
                    for c in 0..<outCh {
                        let globalCh = channelBase + c
                        var sample: Float32 = 0
                        if globalCh < 2, f < inFrames {
                            sample = src[f * inCh + min(globalCh, inCh - 1)] * g
                        }
                        dst[f * outCh + c] = sample
                    }
                }
                endGain = g
                channelBase += outCh
            }
            current = endGain
        }
        guard status == noErr else { throw TapError.status("Creating IO proc", status) }

        disableDeviceInputStreams()

        status = AudioDeviceStart(aggregateID, ioProcID)
        guard status == noErr else { throw TapError.status("Starting audio", status) }
    }

    /// The aggregate's input streams are the output device's own inputs (e.g. a headset mic)
    /// followed by the tap. Turn off everything except the tap so we never open a microphone.
    private func disableDeviceInputStreams() {
        guard let ioProcID else { return }
        let count = caGetObjectList(aggregateID, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count
        guard count > 1,
              let flagsOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>
                .offset(of: \AudioHardwareIOProcStreamUsage.mStreamIsOn) else { return }

        let byteCount = flagsOffset + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: byteCount,
                                                   alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)
        let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        usage.pointee.mIOProc = unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(count)
        for i in 0..<count {
            raw.storeBytes(of: UInt32(i == count - 1 ? 1 : 0),
                           toByteOffset: flagsOffset + i * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var address = caAddress(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(byteCount), raw)
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
