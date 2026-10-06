import Foundation

/// The kind of microphone port discovered by the platform adapter.
public enum AudioInputKind: String, Codable, CaseIterable, Sendable {
    case builtIn
    case bluetoothHFP
    case bluetoothLE
    case other

    public var isBluetooth: Bool {
        self == .bluetoothHFP || self == .bluetoothLE
    }
}

/// One channel reported by the input port. `index` is copied from the active
/// route enumeration; callers must not assume a fixed channel numbering.
public struct AudioInputChannel: Codable, Equatable, Hashable, Sendable {
    public let index: Int
    public let name: String

    public init(index: Int, name: String) {
        self.index = index
        self.name = name
    }
}

/// Value-only microphone information. Platform objects stay outside this package.
public struct AudioInputDescriptor: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let kind: AudioInputKind
    public let channels: [AudioInputChannel]

    public init(id: String, kind: AudioInputKind, channels: [AudioInputChannel]) {
        self.id = id
        self.kind = kind
        self.channels = channels
    }
}

public enum AudioTrackRole: String, Codable, CaseIterable, Sendable {
    case builtInMicrophone
    case bluetoothMicrophone
}

public struct AudioRouteTrack: Codable, Equatable, Sendable {
    public let role: AudioTrackRole
    public let inputID: String
    public let channels: [AudioInputChannel]

    public init(role: AudioTrackRole, inputID: String, channels: [AudioInputChannel]) {
        self.role = role
        self.inputID = inputID
        self.channels = channels
    }
}

public enum AudioRoutingStatus: String, Codable, CaseIterable, Sendable {
    case dualInput
    case bluetoothFallback
    case builtInFallback
    case unavailable
}

/// Describes a temporary route preference applied to this capture decision.
/// It is deliberately not a settings object and cannot write persistent state.
public enum AudioRoutingOverride: String, Codable, CaseIterable, Sendable {
    case none
    case bluetoothTemporarilyPrioritized
}

public struct AudioRouteResolution: Codable, Equatable, Sendable {
    public let status: AudioRoutingStatus
    public let tracks: [AudioRouteTrack]
    public let override: AudioRoutingOverride

    public init(status: AudioRoutingStatus, tracks: [AudioRouteTrack], override: AudioRoutingOverride = .none) {
        self.status = status
        self.tracks = tracks
        self.override = override
    }
}

/// Pure routing policy. Input order is the platform's current enumeration
/// order; channel indices and counts are always taken from those descriptors.
public enum AudioRoutingPolicy {
    /// RECICL1005: discovery must not reconfigure a live capture audio session
    /// merely because a Bluetooth input is absent. A connected output still
    /// allows discovery of an input hidden by the current audio category.
    public static func shouldDiscoverBluetoothInput(
        availableInputs: [AudioInputKind],
        activeInputs: [AudioInputKind],
        hasConnectedBluetoothOutput: Bool
    ) -> Bool {
        availableInputs.contains(where: \.isBluetooth)
            || activeInputs.contains(where: \.isBluetooth)
            || hasConnectedBluetoothOutput
    }

    public static func resolve(
        inputs: [AudioInputDescriptor],
        dualInputSupported: Bool,
        temporarilyPrioritizeBluetooth: Bool = false
    ) -> AudioRouteResolution {
        let validInputs = validatedInputs(inputs)
        let bluetooth = validInputs.first(where: { $0.kind.isBluetooth })
        let builtIn = validInputs.first(where: { $0.kind == .builtIn })
        let override: AudioRoutingOverride = bluetooth != nil && temporarilyPrioritizeBluetooth
            ? .bluetoothTemporarilyPrioritized
            : .none

        if let bluetooth {
            if dualInputSupported, let builtIn {
                return AudioRouteResolution(
                    status: .dualInput,
                    tracks: [track(for: builtIn), track(for: bluetooth)],
                    override: override
                )
            }
            return AudioRouteResolution(
                status: .bluetoothFallback,
                tracks: [track(for: bluetooth)],
                override: override
            )
        }

        if let builtIn {
            return AudioRouteResolution(status: .builtInFallback, tracks: [track(for: builtIn)])
        }
        return AudioRouteResolution(status: .unavailable, tracks: [])
    }

    private static func track(for input: AudioInputDescriptor) -> AudioRouteTrack {
        AudioRouteTrack(
            role: input.kind.isBluetooth ? .bluetoothMicrophone : .builtInMicrophone,
            inputID: input.id,
            channels: input.channels
        )
    }

    /// Port IDs and channel indices are expected to identify distinct inputs
    /// in one route enumeration. Ambiguous descriptors are discarded as a
    /// whole, so an invalid built-in port cannot make a dual route appear ready.
    private static func validatedInputs(_ inputs: [AudioInputDescriptor]) -> [AudioInputDescriptor] {
        var idCounts: [String: Int] = [:]
        for input in inputs { idCounts[input.id, default: 0] += 1 }

        let structurallyValid = inputs.filter { input in
            guard idCounts[input.id] == 1, !input.channels.isEmpty else { return false }
            let indices = input.channels.map(\.index)
            return indices.allSatisfy { $0 >= 0 } && Set(indices).count == indices.count
        }

        var indexCounts: [Int: Int] = [:]
        for input in structurallyValid {
            for channel in input.channels { indexCounts[channel.index, default: 0] += 1 }
        }
        return structurallyValid.filter { input in
            input.channels.allSatisfy { indexCounts[$0.index] == 1 }
        }
    }
}

public enum AudioRecordingTrackStatus: String, Codable, CaseIterable, Sendable {
    case active
    case disconnected
    case deferredForNextTake
}

public struct AudioRecordingTrackState: Codable, Equatable, Sendable {
    public let track: AudioRouteTrack
    public let status: AudioRecordingTrackStatus

    public init(track: AudioRouteTrack, status: AudioRecordingTrackStatus) {
        self.track = track
        self.status = status
    }
}

public enum AudioRecordingRouteEvent: Codable, Equatable, Sendable {
    case inputDisconnected(id: String)
    case inputAvailable(AudioInputDescriptor)
}

/// A take's route is frozen at recording start. Route changes are recorded as
/// track state or deferred inputs; they never replace the take's tracks.
public struct AudioRecordingRouteState: Codable, Equatable, Sendable {
    public let tracks: [AudioRecordingTrackState]
    public let deferredInputs: [AudioInputDescriptor]

    public init(resolution: AudioRouteResolution) {
        tracks = resolution.tracks.map { AudioRecordingTrackState(track: $0, status: .active) }
        deferredInputs = []
    }

    private init(tracks: [AudioRecordingTrackState], deferredInputs: [AudioInputDescriptor]) {
        self.tracks = tracks
        self.deferredInputs = deferredInputs
    }

    public func applying(_ event: AudioRecordingRouteEvent) -> AudioRecordingRouteState {
        switch event {
        case let .inputDisconnected(id):
            let updatedTracks = tracks.map { item in
                guard item.track.inputID == id else { return item }
                return AudioRecordingTrackState(track: item.track, status: .disconnected)
            }
            return AudioRecordingRouteState(tracks: updatedTracks, deferredInputs: deferredInputs)

        case let .inputAvailable(input):
            if let index = tracks.firstIndex(where: { $0.track.inputID == input.id }),
               tracks[index].status == .disconnected {
                var updatedTracks = tracks
                updatedTracks[index] = AudioRecordingTrackState(
                    track: tracks[index].track,
                    status: .deferredForNextTake
                )
                return AudioRecordingRouteState(
                    tracks: updatedTracks,
                    deferredInputs: appendOnce(input, to: deferredInputs)
                )
            }
            return AudioRecordingRouteState(
                tracks: tracks,
                deferredInputs: appendOnce(input, to: deferredInputs)
            )
        }
    }

    private func appendOnce(_ input: AudioInputDescriptor, to values: [AudioInputDescriptor]) -> [AudioInputDescriptor] {
        guard !values.contains(where: { $0.id == input.id }) else { return values }
        return values + [input]
    }
}

public struct AudioPauseInterval: Codable, Equatable, Sendable {
    public let hostStartTime: Double
    public let hostEndTime: Double

    public init(hostStartTime: Double, hostEndTime: Double) {
        self.hostStartTime = hostStartTime
        self.hostEndTime = hostEndTime
    }
}

/// One continuous source-audio range and its start in the pause-free output.
public struct AudioTimelineSegment: Codable, Equatable, Sendable {
    public let sourceHostStartTime: Double
    public let sourceHostEndTime: Double
    public let outputStartTime: Double

    public init(sourceHostStartTime: Double, sourceHostEndTime: Double, outputStartTime: Double) {
        self.sourceHostStartTime = sourceHostStartTime
        self.sourceHostEndTime = sourceHostEndTime
        self.outputStartTime = outputStartTime
    }

    public var duration: Double { sourceHostEndTime - sourceHostStartTime }
}

/// Maps host-time capture ranges to a continuous output timeline, removing
/// paused intervals and merging overlapping pause reports deterministically.
public enum AudioTimelinePolicy {
    public static func segments(
        recordingStartHostTime: Double,
        recordingEndHostTime: Double,
        pauses: [AudioPauseInterval]
    ) -> [AudioTimelineSegment] {
        guard recordingStartHostTime.isFinite, recordingEndHostTime.isFinite else { return [] }
        let recordingStartHostTime = max(0, recordingStartHostTime)
        let recordingEndHostTime = max(0, recordingEndHostTime)
        guard recordingEndHostTime > recordingStartHostTime else { return [] }

        let clippedPauses = pauses.compactMap { pause -> AudioPauseInterval? in
            guard pause.hostStartTime.isFinite, pause.hostEndTime.isFinite else { return nil }
            let pauseStart = max(0, pause.hostStartTime)
            let pauseEnd = max(0, pause.hostEndTime)
            guard pauseEnd > pauseStart else { return nil }
            let start = max(recordingStartHostTime, pauseStart)
            let end = min(recordingEndHostTime, pauseEnd)
            guard end > start else { return nil }
            return AudioPauseInterval(hostStartTime: start, hostEndTime: end)
        }.sorted { lhs, rhs in
            lhs.hostStartTime == rhs.hostStartTime
                ? lhs.hostEndTime < rhs.hostEndTime
                : lhs.hostStartTime < rhs.hostStartTime
        }

        var merged: [AudioPauseInterval] = []
        for pause in clippedPauses {
            if let last = merged.last, pause.hostStartTime <= last.hostEndTime {
                merged[merged.count - 1] = AudioPauseInterval(
                    hostStartTime: last.hostStartTime,
                    hostEndTime: max(last.hostEndTime, pause.hostEndTime)
                )
            } else {
                merged.append(pause)
            }
        }

        var result: [AudioTimelineSegment] = []
        var sourceCursor = recordingStartHostTime
        var outputCursor = 0.0
        for pause in merged {
            if pause.hostStartTime > sourceCursor {
                let segment = AudioTimelineSegment(
                    sourceHostStartTime: sourceCursor,
                    sourceHostEndTime: pause.hostStartTime,
                    outputStartTime: outputCursor
                )
                result.append(segment)
                outputCursor += segment.duration
            }
            sourceCursor = max(sourceCursor, pause.hostEndTime)
        }
        if recordingEndHostTime > sourceCursor {
            result.append(AudioTimelineSegment(
                sourceHostStartTime: sourceCursor,
                sourceHostEndTime: recordingEndHostTime,
                outputStartTime: outputCursor
            ))
        }
        return result
    }
}
