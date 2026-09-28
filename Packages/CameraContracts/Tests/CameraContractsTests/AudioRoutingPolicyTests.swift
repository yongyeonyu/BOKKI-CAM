import Foundation
import Testing
@testable import CameraContracts

private func audioInput(
    _ id: String,
    kind: AudioInputKind,
    channelIndices: [Int]
) -> AudioInputDescriptor {
    AudioInputDescriptor(
        id: id,
        kind: kind,
        channels: channelIndices.map { AudioInputChannel(index: $0, name: "Channel \($0)") }
    )
}

@Test func audioRoutingBuildsDualTrackRouteFromDiscoveredChannels() throws {
    let builtIn = audioInput("built-in", kind: .builtIn, channelIndices: [3, 8])
    let airPods = audioInput("airpods-hfp", kind: .bluetoothHFP, channelIndices: [12])

    let result = AudioRoutingPolicy.resolve(inputs: [builtIn, airPods], dualInputSupported: true)

    #expect(result.status == .dualInput)
    #expect(result.tracks.map(\.role) == [.builtInMicrophone, .bluetoothMicrophone])
    #expect(result.tracks.map(\.inputID) == ["built-in", "airpods-hfp"])
    #expect(result.tracks.map { $0.channels.map(\.index) } == [[3, 8], [12]])
    #expect(try JSONDecoder().decode(AudioRouteResolution.self, from: JSONEncoder().encode(result)) == result)
}

@Test func audioRoutingUsesBluetoothFallbackOrExistingBuiltInBehavior() {
    let builtIn = audioInput("built-in", kind: .builtIn, channelIndices: [2])
    let bluetoothLE = audioInput("airpods-le", kind: .bluetoothLE, channelIndices: [5, 9])

    let bluetoothOnly = AudioRoutingPolicy.resolve(
        inputs: [builtIn, bluetoothLE], dualInputSupported: false
    )
    #expect(bluetoothOnly.status == .bluetoothFallback)
    #expect(bluetoothOnly.tracks.map(\.inputID) == ["airpods-le"])

    let builtInOnly = AudioRoutingPolicy.resolve(inputs: [builtIn], dualInputSupported: true)
    #expect(builtInOnly.status == .builtInFallback)
    #expect(builtInOnly.tracks.map(\.inputID) == ["built-in"])

    let unavailable = AudioRoutingPolicy.resolve(inputs: [], dualInputSupported: true)
    #expect(unavailable.status == .unavailable)
    #expect(unavailable.tracks.isEmpty)
}

@Test func audioRoutingDiscardsAmbiguousOrInvalidPortDescriptors() {
    let emptyBuiltIn = audioInput("empty-built-in", kind: .builtIn, channelIndices: [])
    let bluetooth = audioInput("airpods", kind: .bluetoothHFP, channelIndices: [4])
    let noValidBuiltIn = AudioRoutingPolicy.resolve(
        inputs: [emptyBuiltIn, bluetooth], dualInputSupported: true
    )
    #expect(noValidBuiltIn.status == .bluetoothFallback)
    #expect(noValidBuiltIn.tracks.map(\.inputID) == ["airpods"])

    let negativeBuiltIn = AudioInputDescriptor(
        id: "negative-built-in",
        kind: .builtIn,
        channels: [AudioInputChannel(index: -1, name: "invalid")]
    )
    #expect(AudioRoutingPolicy.resolve(
        inputs: [negativeBuiltIn, bluetooth], dualInputSupported: true
    ).tracks.map(\.inputID) == ["airpods"])

    let duplicateChannels = AudioInputDescriptor(
        id: "duplicate-channel-built-in",
        kind: .builtIn,
        channels: [AudioInputChannel(index: 2, name: "left"), AudioInputChannel(index: 2, name: "right")]
    )
    #expect(AudioRoutingPolicy.resolve(
        inputs: [duplicateChannels, bluetooth], dualInputSupported: true
    ).status == .bluetoothFallback)

    let duplicateID = audioInput("airpods", kind: .bluetoothLE, channelIndices: [7])
    #expect(AudioRoutingPolicy.resolve(
        inputs: [bluetooth, duplicateID], dualInputSupported: true
    ).status == .unavailable)

    let duplicateGlobalChannel = audioInput("built-in", kind: .builtIn, channelIndices: [4])
    #expect(AudioRoutingPolicy.resolve(
        inputs: [duplicateGlobalChannel, bluetooth], dualInputSupported: true
    ).status == .unavailable)
}

@Test func temporaryBluetoothPriorityDoesNotMutateAnyPreferenceState() throws {
    let builtIn = audioInput("built-in", kind: .builtIn, channelIndices: [0])
    let airPods = audioInput("airpods", kind: .bluetoothHFP, channelIndices: [4])

    let defaultResult = AudioRoutingPolicy.resolve(inputs: [builtIn, airPods], dualInputSupported: true)
    let prioritized = AudioRoutingPolicy.resolve(
        inputs: [builtIn, airPods],
        dualInputSupported: true,
        temporarilyPrioritizeBluetooth: true
    )

    #expect(defaultResult.override == .none)
    #expect(prioritized.override == .bluetoothTemporarilyPrioritized)
    #expect(prioritized.tracks == defaultResult.tracks)
    #expect(try JSONDecoder().decode(AudioRouteResolution.self, from: JSONEncoder().encode(prioritized)) == prioritized)
}

@Test func recordingRouteStaysFrozenAcrossDisconnectReconnectAndNewInput() throws {
    let builtIn = audioInput("built-in", kind: .builtIn, channelIndices: [1])
    let airPods = audioInput("airpods", kind: .bluetoothHFP, channelIndices: [6])
    let route = AudioRoutingPolicy.resolve(inputs: [builtIn, airPods], dualInputSupported: true)
    let initial = AudioRecordingRouteState(resolution: route)

    let disconnected = initial.applying(.inputDisconnected(id: "airpods"))
    #expect(disconnected.tracks.map(\.status) == [.active, .disconnected])
    #expect(disconnected.tracks.map(\.track.inputID) == ["built-in", "airpods"])

    let reconnected = disconnected.applying(.inputAvailable(airPods))
    #expect(reconnected.tracks.map(\.status) == [.active, .deferredForNextTake])
    #expect(reconnected.tracks.map(\.track.inputID) == ["built-in", "airpods"])
    #expect(reconnected.deferredInputs == [airPods])

    let newMic = audioInput("new-bluetooth", kind: .bluetoothLE, channelIndices: [13])
    let newInput = reconnected.applying(.inputAvailable(newMic))
    #expect(newInput.tracks == reconnected.tracks)
    #expect(newInput.deferredInputs.map(\.id) == ["airpods", "new-bluetooth"])
    #expect(try JSONDecoder().decode(AudioRecordingRouteState.self, from: JSONEncoder().encode(newInput)) == newInput)
}

@Test func audioTimelineRemovesAndMergesPausedHostRanges() throws {
    let segments = AudioTimelinePolicy.segments(
        recordingStartHostTime: 100,
        recordingEndHostTime: 120,
        pauses: [
            AudioPauseInterval(hostStartTime: 105, hostEndTime: 108),
            AudioPauseInterval(hostStartTime: 107, hostEndTime: 110),
            AudioPauseInterval(hostStartTime: 115, hostEndTime: 125),
            AudioPauseInterval(hostStartTime: 90, hostEndTime: 101)
        ]
    )

    #expect(segments == [
        AudioTimelineSegment(sourceHostStartTime: 101, sourceHostEndTime: 105, outputStartTime: 0),
        AudioTimelineSegment(sourceHostStartTime: 110, sourceHostEndTime: 115, outputStartTime: 4)
    ])
    #expect(segments.reduce(0) { $0 + $1.duration } == 9)
    #expect(try JSONDecoder().decode([AudioTimelineSegment].self, from: JSONEncoder().encode(segments)) == segments)
}

@Test func audioTimelineReturnsEmptyForInvalidRecordingRangeAndUnpausedForFullRange() {
    #expect(AudioTimelinePolicy.segments(
        recordingStartHostTime: 4,
        recordingEndHostTime: 4,
        pauses: []
    ).isEmpty)

    #expect(AudioTimelinePolicy.segments(
        recordingStartHostTime: 2,
        recordingEndHostTime: 5,
        pauses: []
    ) == [AudioTimelineSegment(sourceHostStartTime: 2, sourceHostEndTime: 5, outputStartTime: 0)])
}

@Test func audioTimelineClampsNegativeHostTimesAndSkipsNonfiniteValues() {
    #expect(AudioTimelinePolicy.segments(
        recordingStartHostTime: -4,
        recordingEndHostTime: 8,
        pauses: [
            AudioPauseInterval(hostStartTime: -2, hostEndTime: 2),
            AudioPauseInterval(hostStartTime: 5, hostEndTime: .infinity),
            AudioPauseInterval(hostStartTime: .nan, hostEndTime: 7)
        ]
    ) == [
        AudioTimelineSegment(sourceHostStartTime: 2, sourceHostEndTime: 8, outputStartTime: 0)
    ])

    #expect(AudioTimelinePolicy.segments(
        recordingStartHostTime: .nan,
        recordingEndHostTime: 10,
        pauses: []
    ).isEmpty)
}
