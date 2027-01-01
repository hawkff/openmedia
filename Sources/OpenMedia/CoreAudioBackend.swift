import CoreAudio
import Foundation
import OpenMediaCore

@MainActor
final class CoreAudioBackend: AudioBackend {
    private struct Observation {
        let device: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private var systemObservation: Observation?
    private var deviceObservations: [Observation] = []
    private var observedOutput: AudioObservationKey?
    private var balance = VolumeBalanceMemory()
    private var onChange: (@MainActor () -> Void)?

    func start(onChange: @escaping @MainActor () -> Void) throws {
        stop()
        self.onChange = onChange
        do {
            systemObservation = try observe(
                AudioObjectID(kAudioObjectSystemObject),
                address(kAudioHardwarePropertyDefaultOutputDevice)
            )
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        onChange = nil
        removeDeviceObservations()
        if let systemObservation {
            remove(systemObservation)
        }
        systemObservation = nil
    }

    func read() throws -> AudioSnapshot {
        let device = try defaultOutput()
        guard device != kAudioObjectUnknown else {
            removeDeviceObservations()
            balance = VolumeBalanceMemory()
            throw AudioFailure.noOutput
        }
        let channels = try volumeChannels(device)
        balance.observe(deviceID: device, channels: channels)
        let muteAddress = address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput)
        let muteAvailable = has(device, muteAddress)
        let muted: Bool? = muteAvailable
            ? (try? numeric(device, muteAddress, initial: UInt32(0))).map { $0 != 0 }
            : nil
        let snapshot = AudioSnapshot(
            deviceID: device, deviceName: string(device, kAudioObjectPropertyName) ?? "Audio output",
            transport: transport(device), channels: channels,
            canSetVolume: !channels.isEmpty && channels.allSatisfy {
                settable(device, address(
                    kAudioDevicePropertyVolumeScalar,
                    scope: kAudioObjectPropertyScopeOutput, element: $0.element
                ))
            },
            isMuted: muted, canSetMute: muted != nil && settable(device, muteAddress)
        )
        if onChange != nil {
            try updateObservations(snapshot, muteAvailable: muteAvailable)
        }
        return snapshot
    }

    func setVolume(_ value: Double, expectedDevice: UInt32) throws {
        _ = try VolumeMath.bounded(value)
        let snapshot = try read()
        guard snapshot.deviceID == expectedDevice else { throw AudioFailure.outputChanged }
        guard snapshot.canSetVolume else { throw AudioFailure.unsupported }
        let changes = try balance.changes(deviceID: expectedDevice, channels: snapshot.channels, target: value)
        try VolumeMath.apply(changes, validate: { element in
            try requireWritable(expectedDevice, volumeAddress(element))
        }, write: { element, scalar in
            var scalar = Float32(scalar)
            try write(expectedDevice, volumeAddress(element), value: &scalar)
        })
    }

    func setMuted(_ muted: Bool, expectedDevice: UInt32) throws {
        let snapshot = try read()
        guard snapshot.deviceID == expectedDevice else { throw AudioFailure.outputChanged }
        guard snapshot.canSetMute else { throw AudioFailure.unsupported }
        let property = address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput)
        try requireWritable(expectedDevice, property)
        var value: UInt32 = muted ? 1 : 0
        try write(expectedDevice, property, value: &value)
    }

    private func volumeChannels(_ device: AudioObjectID) throws -> [VolumeChannel] {
        let mainControl = address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput)
        var readOnlyMain: [VolumeChannel] = []
        if has(device, mainControl) {
            let value = try scalar(device, mainControl)
            let channel = VolumeChannel(element: kAudioObjectPropertyElementMain, value: value)
            if settable(device, mainControl) {
                return [channel]
            }
            readOnlyMain = [channel]
        }
        // Only a true stereo output uses the pair fallback; multichannel layouts need separate policy.
        guard try outputChannelCount(device) == 2 else { return readOnlyMain }
        var pair: [UInt32] = [0, 0]
        var bytes = UInt32(MemoryLayout<UInt32>.size * pair.count)
        var property = address(kAudioDevicePropertyPreferredChannelsForStereo, scope: kAudioObjectPropertyScopeOutput)
        let status = pair.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(device, &property, 0, nil, &bytes, $0.baseAddress!)
        }
        guard status == noErr, bytes == MemoryLayout<UInt32>.size * 2,
              AudioBufferLayout.isStereoPair(pair)
        else { return readOnlyMain }
        var channels: [VolumeChannel] = []
        for element in pair {
            let property = address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: element)
            guard has(device, property) else { return readOnlyMain }
            try channels.append(VolumeChannel(element: element, value: scalar(device, property)))
        }
        return channels
    }

    private func outputChannelCount(_ device: AudioObjectID) throws -> Int {
        var property = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeOutput)
        var bytes: UInt32 = 0
        try requireSuccess(AudioObjectGetPropertyDataSize(device, &property, 0, nil, &bytes), "read the output layout")
        guard let headerBytes = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers),
              bytes >= headerBytes, bytes <= 1_048_576
        else {
            throw AudioFailure.invalidProperty
        }
        let memory = UnsafeMutableRawPointer.allocate(
            byteCount: Int(bytes), alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { memory.deallocate() }
        let capacity = bytes
        try requireSuccess(
            AudioObjectGetPropertyData(device, &property, 0, nil, &bytes, memory),
            "read the output layout"
        )
        guard bytes <= capacity else { throw AudioFailure.invalidProperty }
        return try AudioBufferLayout.channelCount(memory, bytes: Int(bytes))
    }

    private func defaultOutput() throws -> AudioObjectID {
        try numeric(
            AudioObjectID(kAudioObjectSystemObject),
            address(kAudioHardwarePropertyDefaultOutputDevice), initial: AudioObjectID(0)
        )
    }

    private func requireCurrent(_ device: AudioObjectID) throws {
        guard try defaultOutput() == device else { throw AudioFailure.outputChanged }
    }

    private func requireWritable(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) throws {
        try requireCurrent(device)
        guard settable(device, property) else { throw AudioFailure.unsupported }
    }

    private func volumeAddress(_ element: UInt32) -> AudioObjectPropertyAddress {
        address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: element)
    }

    private func scalar(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) throws -> Double {
        let value = try Double(numeric(device, property, initial: Float32(0)))
        guard value.isFinite, (0 ... 1).contains(value) else { throw AudioFailure.invalidProperty }
        return value
    }

    private func numeric<T: BitwiseCopyable>(
        _ device: AudioObjectID, _ property: AudioObjectPropertyAddress, initial: T
    ) throws -> T {
        var property = property
        var result = initial
        var bytes = UInt32(MemoryLayout<T>.size)
        try requireSuccess(
            AudioObjectGetPropertyData(device, &property, 0, nil, &bytes, &result),
            "read an audio property"
        )
        guard bytes == MemoryLayout<T>.size else { throw AudioFailure.invalidProperty }
        return result
    }

    private func write<T: BitwiseCopyable>(
        _ device: AudioObjectID, _ property: AudioObjectPropertyAddress, value: inout T
    ) throws {
        var property = property
        try requireSuccess(
            AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<T>.size), &value),
            "change an audio property"
        )
    }

    private func string(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector)
        var pointer: UnsafeRawPointer?
        var bytes = UInt32(MemoryLayout<UnsafeRawPointer?>.size)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &bytes, &pointer) == noErr,
              bytes == MemoryLayout<UnsafeRawPointer?>.size, let pointer
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeRetainedValue() as String
    }

    private func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func has(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        return AudioObjectHasProperty(device, &property)
    }

    private func settable(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        var result: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &property, &result) == noErr && result.boolValue
    }

    private func requireSuccess(_ status: OSStatus, _ operation: String) throws {
        if status != noErr {
            throw AudioFailure.status(operation, status)
        }
    }

    private func observe(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) throws -> Observation {
        var property = property
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.onChange?() }
        }
        try requireSuccess(
            AudioObjectAddPropertyListenerBlock(device, &property, .main, block),
            "monitor audio changes"
        )
        return Observation(device: device, address: property, block: block)
    }

    private func remove(_ observation: Observation) {
        var property = observation.address
        AudioObjectRemovePropertyListenerBlock(observation.device, &property, .main, observation.block)
    }

    private func removeDeviceObservations() {
        deviceObservations.forEach(remove)
        deviceObservations.removeAll()
        observedOutput = nil
    }

    private func updateObservations(_ snapshot: AudioSnapshot, muteAvailable: Bool) throws {
        let key = AudioObservationKey(snapshot, muteAvailable: muteAvailable)
        guard observedOutput != key else { return }
        removeDeviceObservations()
        do {
            var properties = key.elements.map {
                address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: $0)
            }
            properties.append(address(kAudioDevicePropertyDeviceIsAlive))
            properties.append(address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeOutput))
            if key.muteAvailable {
                properties.append(address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput))
            }
            for property in properties {
                try deviceObservations.append(observe(snapshot.deviceID, property))
            }
            observedOutput = key
        } catch {
            removeDeviceObservations()
            throw error
        }
    }
}

private extension CoreAudioBackend {
    func transport(_ device: AudioObjectID) -> AudioSnapshot.Transport {
        guard let type = try? numeric(device, address(kAudioDevicePropertyTransportType), initial: UInt32(0)),
              type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE
        else { return .other }
        return .bluetooth(modelUID: string(device, kAudioDevicePropertyModelUID))
    }
}
