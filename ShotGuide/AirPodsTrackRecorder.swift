@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CoreMedia
import Foundation

/// Records the built-in and Bluetooth microphone inputs as separate, recoverable CAF files.
/// This owns the audio session only while a take is active and restores its prior configuration
/// when the take finishes.
final class AirPodsTrackRecorder: @unchecked Sendable {
    static let shared = AirPodsTrackRecorder()

    typealias Role = AirPodsAudioJournal.Role
    typealias Segment = AirPodsAudioJournal.Segment
    typealias Track = AirPodsAudioJournal.Track
    typealias PauseInterval = AirPodsAudioJournal.PauseInterval
    typealias AirPodsAudioTake = AirPodsAudioJournal.Take
    typealias StartMode = AirPodsAudioJournal.StartMode

    struct StartStatus: Codable, Sendable {
        let mode: StartMode
        let roles: [Role]
        let fallbackReason: String?
        let message: String
    }

    enum RecorderError: LocalizedError {
        case alreadyRecording
        case noBluetoothInput
        case permissionDenied
        case unsupportedRoute(String)
        case engine(String)
        case file(String)
        case noAudioWritten
        case notRecording

        var errorDescription: String? {
            switch self {
            case .alreadyRecording: "AirPods audio recording is already in progress."
            case .noBluetoothInput: "No Bluetooth microphone input is available."
            case .permissionDenied: "Microphone permission has not been granted."
            case .unsupportedRoute(let reason): "The audio input route could not be set: \(reason)"
            case .engine(let reason): "The audio engine could not be started: \(reason)"
            case .file(let reason): "The audio file could not be written: \(reason)"
            case .noAudioWritten: "The take could not be completed because no audio frames were saved."
            case .notRecording: "There is no AirPods audio take in progress."
            }
        }
    }

    private struct InputChannel: Sendable {
        let role: Role
        let uid: String
        let globalChannel: Int32
    }

    private final class OpenTrack: @unchecked Sendable {
        let role: Role
        let uid: String
        let url: URL
        let file: AVAudioFile
        let format: AVAudioFormat
        let discontinuity: String?
        var hostStartSeconds: Double?
        var frameCount: Int64 = 0

        init(role: Role, uid: String, url: URL, file: AVAudioFile, format: AVAudioFormat, discontinuity: String?) {
            self.role = role
            self.uid = uid
            self.url = url
            self.file = file
            self.format = format
            self.discontinuity = discontinuity
        }
    }

    private struct SavedSession {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions
        let preferredInput: AVAudioSessionPortDescription?
    }

    /// AIRQUEUE1109: start, pause, resume, finish and route changes all mutate the take's engine, session and
    /// journal state, so they run one at a time here. Never enter it from code already on it.
    private let lifecycleQueue = DispatchQueue(label: "com.taption.shotguide.airpods-lifecycle", qos: .userInitiated)
    private let stateLock = NSRecursiveLock()
    private let writeLock = NSRecursiveLock()
    private var active = false
    private var pausedStorage = false
    private var paused: Bool {
        get { writeLock.lock(); defer { writeLock.unlock() }; return pausedStorage }
        set { writeLock.lock(); defer { writeLock.unlock() }; pausedStorage = newValue }
    }
    private var engine: AVAudioEngine?
    private var openTracks: [Role: OpenTrack] = [:]
    private var takeStorage: AirPodsAudioTake?
    private var take: AirPodsAudioTake? {
        get { writeLock.lock(); defer { writeLock.unlock() }; return takeStorage }
        set { writeLock.lock(); defer { writeLock.unlock() }; takeStorage = newValue }
    }
    private var directory: URL?
    private var journalURL: URL?
    private var savedSession: SavedSession?
    private var routeObserver: NSObjectProtocol?
    private var routeChangePendingReason: String?
    private var writeFailurePending = false
    private var nextSegmentNumber: [Role: Int] = [:]
    private var bluetoothUID: String?
    private var builtInUID: String?
    private var bluetoothDisconnected = false
    private var sampleRate: Double = 48_000
    private var statusStorage = "Idle"
    private var statusHandlerStorage: (@Sendable (String) -> Void)?
    private var levelHandlerStorage: (@Sendable (Role, Float, Float) -> Void)?
    private var lastLevelHostSeconds: Double = 0

    private init() {}

    /// True for the entire take, including pauses, so capture services can preserve ownership.
    var isActive: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return active
    }

    /// AIRMONO1018A: which capture-audio channel carries the AirPods microphone while a dual-route
    /// take runs (nil otherwise). Read on the audio callback queue.
    private var airPodsChannelStorage: Int?
    var airPodsChannelIndex: Int? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return active ? airPodsChannelStorage : nil }
        set { stateLock.lock(); defer { stateLock.unlock() }; airPodsChannelStorage = newValue }
    }

    var statusHandler: (@Sendable (String) -> Void)? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return statusHandlerStorage }
        set { stateLock.lock(); defer { stateLock.unlock() }; statusHandlerStorage = newValue }
    }

    /// AIRWGT2801/MICWGT2901: live per-input level (role, RMS dB, peak dB), ~10 Hz while recording.
    var levelHandler: (@Sendable (Role, Float, Float) -> Void)? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return levelHandlerStorage }
        set { stateLock.lock(); defer { stateLock.unlock() }; levelHandlerStorage = newValue }
    }

    static var hasBluetoothMicrophone: Bool {
        !bluetoothInputs(in: AVAudioSession.sharedInstance().availableInputs ?? []).isEmpty
    }

    static var shouldDiscoverBluetoothMicrophone: Bool {
        let session = AVAudioSession.sharedInstance()
        func kind(_ port: AVAudioSessionPortDescription) -> AudioInputKind {
            switch port.portType {
            case .bluetoothHFP: return .bluetoothHFP
            case .bluetoothLE: return .bluetoothLE
            case .builtInMic: return .builtIn
            default: return .other
            }
        }
        return AudioRoutingPolicy.shouldDiscoverBluetoothInput(
            availableInputs: (session.availableInputs ?? []).map(kind),
            activeInputs: session.currentRoute.inputs.map(kind),
            hasConnectedBluetoothOutput: session.currentRoute.outputs.contains {
                [.bluetoothHFP, .bluetoothLE, .bluetoothA2DP].contains($0.portType)
            }
        )
    }

    /// Returns nil only when there is no Bluetooth microphone input to record.
    /// AIRSTALL1108: blocks for seconds while the Bluetooth route switches; call it off the main thread.
    func startIfAvailable(directory: URL) throws -> StartStatus? {
        try lifecycleQueue.sync { try startOnLifecycleQueue(directory: directory) }
    }

    private func startOnLifecycleQueue(directory: URL) throws -> StartStatus? {
        stateLock.lock()
        let wasActive = active
        stateLock.unlock()
        guard !wasActive else { throw RecorderError.alreadyRecording }

        let session = AVAudioSession.sharedInstance()
        let originalSession = SavedSession(
            category: session.category, mode: session.mode,
            options: session.categoryOptions, preferredInput: session.preferredInput
        )
        savedSession = originalSession
        var preparedSessionForDiscovery = false

        func restoreAfterFailure(_ error: Error) -> Error {
            guard let restorationFailure = restoreSession() else { return error }
            return RecorderError.unsupportedRoute(
                "\(error.localizedDescription); audio session restoration failed: \(restorationFailure)"
            )
        }

        // AIR18T1004: availableInputs depends on the active session category/mode.
        // A capture-owned Video session may not list Bluetooth until this recorder
        // selects a Bluetooth-capable category and activates the application session.
        var bluetooth = Self.bluetoothInputs(in: session.availableInputs ?? []).first
        if bluetooth == nil {
            // Permission is never requested implicitly. With no already-visible
            // Bluetooth input, an ungranted permission cannot produce a take.
            guard AVAudioApplication.shared.recordPermission == .granted else {
                savedSession = nil
                return nil
            }
            preparedSessionForDiscovery = true
            do {
                let supportsBluetoothInput = session.category == .playAndRecord
                    && session.mode == .videoRecording
                    && session.categoryOptions.contains(.allowBluetoothHFP)
                if !supportsBluetoothInput {
                    try session.setCategory(
                        .playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP]
                    )
                }
                try session.setActive(true)
            } catch {
                throw restoreAfterFailure(error)
            }
            bluetooth = Self.bluetoothInputs(in: session.availableInputs ?? []).first
            guard bluetooth != nil else {
                if let restorationFailure = restoreSession() {
                    throw RecorderError.unsupportedRoute(
                        "No Bluetooth microphone was discovered; audio session restoration failed: \(restorationFailure)"
                    )
                }
                return nil
            }
        }
        guard let bluetooth else {
            savedSession = nil
            return nil
        }

        guard AVAudioApplication.shared.recordPermission == .granted else {
            if preparedSessionForDiscovery {
                throw restoreAfterFailure(RecorderError.permissionDenied)
            }
            savedSession = nil
            throw RecorderError.permissionDenied
        }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            if preparedSessionForDiscovery { throw restoreAfterFailure(error) }
            savedSession = nil
            throw error
        }
        self.directory = directory
        journalURL = directory.appendingPathComponent("airpods-audio-take.json")
        bluetoothUID = bluetooth.uid
        bluetoothDisconnected = false
        builtInUID = session.availableInputs?.first(where: { $0.portType == .builtInMic })?.uid
        nextSegmentNumber = [.iPhone: 0, .AirPods: 0]
        writeFailurePending = false

        var fallbackReason: String?
        var mode: StartMode
        do {
            if #available(iOS 26.2, *) {
                try session.setCategory(.multiRoute, mode: .dualRoute, options: [.allowBluetoothHFP])
                try session.setActive(true)
                let channels = Self.routeChannels(session.currentRoute.inputs)
                guard channels.contains(where: { $0.role == .AirPods && $0.uid == bluetooth.uid }),
                      channels.contains(where: { $0.role == .iPhone }) else {
                    throw RecorderError.unsupportedRoute("multiRoute did not expose both independent inputs")
                }
                builtInUID = channels.first(where: { $0.role == .iPhone })?.uid ?? builtInUID
                airPodsChannelIndex = channels.first(where: { $0.role == .AirPods }).map { Int($0.globalChannel) }
                beginTake(mode: .dualRoute)
                try configureEngine(channels: channels, discontinuity: "takeStart")
                mode = .dualRoute
            } else {
                throw RecorderError.unsupportedRoute("dualRoute requires iOS 26.2")
            }
        } catch {
            stopEngineAndCloseSegments()
            setActive(false)
            take = nil
            airPodsChannelIndex = nil
            do {
                try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP])
                try session.setPreferredInput(bluetooth)
                try session.setActive(true)
                if builtInUID == nil {
                    builtInUID = session.availableInputs?.first(where: { $0.portType == .builtInMic })?.uid
                        ?? session.currentRoute.inputs.first(where: { $0.portType == .builtInMic })?.uid
                }
                let inputs = Self.routeChannels(session.currentRoute.inputs)
                guard let airPods = inputs.first(where: { $0.role == .AirPods && $0.uid == bluetooth.uid }) else {
                    throw RecorderError.unsupportedRoute("Bluetooth microphone did not become the active input")
                }
                beginTake(mode: .bluetoothOnly)
                try configureEngine(channels: [airPods], discontinuity: "takeStart")
                mode = .bluetoothOnly
                fallbackReason = error.localizedDescription
            } catch {
                stopEngineAndCloseSegments()
                setActive(false)
                take = nil
                let restorationFailure = restoreSession()
                self.directory = nil
                self.journalURL = nil
                if let restorationFailure {
                    throw RecorderError.unsupportedRoute(
                        "\(error.localizedDescription); audio session restoration failed: \(restorationFailure)"
                    )
                }
                throw error
            }
        }

        let roles: [Role] = {
            writeLock.lock()
            defer { writeLock.unlock() }
            return openTracks.keys.sorted { $0.rawValue < $1.rawValue }
        }()
        let status = StartStatus(
            mode: mode,
            roles: roles,
            fallbackReason: fallbackReason,
            message: mode == .dualRoute
                ? "Recording the iPhone and AirPods inputs as separate tracks."
                : "Recording only the AirPods input separately. \(fallbackReason ?? "")"
        )
        mutateTake { $0.fallbackReason = fallbackReason }
        paused = false
        routeChangePendingReason = nil
        installRouteObserver()
        updateStatus(status.message)
        persistJournal(allowEmpty: true)
        return status
    }

    func pause() throws { try lifecycleQueue.sync { try pauseOnLifecycleQueue() } }

    private func pauseOnLifecycleQueue() throws {
        guard active, !paused else { throw RecorderError.notRecording }
        let now = Self.hostSeconds()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        stopOpenSegments()
        if let now {
            mutateTake { $0.pauseIntervals.append(PauseInterval(hostStartSeconds: now, hostEndSeconds: now)) }
        }
        paused = true
        updateStatus("AirPods audio recording paused")
        persistJournal(allowEmpty: true)
    }

    func resume() throws { try lifecycleQueue.sync { try resumeOnLifecycleQueue() } }

    private func resumeOnLifecycleQueue() throws {
        guard active, paused else { throw RecorderError.notRecording }
        let routeInputs = AVAudioSession.sharedInstance().currentRoute.inputs
        if !routeInputs.contains(where: { $0.uid == bluetoothUID && Self.isBluetoothMicrophone($0) }) {
            bluetoothDisconnected = true
            routeChangePendingReason = "bluetoothDisconnectedWhilePaused"
        }
        let channels = currentChannelsForFrozenInputs()
        guard !channels.isEmpty else { throw RecorderError.unsupportedRoute("resume has no still-connected frozen input") }
        try configureEngine(channels: channels, discontinuity: routeChangePendingReason ?? "resume")
        let resumeTime = Self.hostSeconds()
        if let resumeTime {
            mutateTake { current in
                guard let index = current.pauseIntervals.indices.last else { return }
                let old = current.pauseIntervals[index]
                current.pauseIntervals[index] = PauseInterval(hostStartSeconds: old.hostStartSeconds, hostEndSeconds: resumeTime)
            }
        }
        paused = false
        updateStatus("AirPods audio recording resumed")
        persistJournal(allowEmpty: true)
    }

    func finish() throws -> AirPodsAudioTake? { try lifecycleQueue.sync { try finishOnLifecycleQueue() } }

    private func finishOnLifecycleQueue() throws -> AirPodsAudioTake? {
        guard active, take != nil else { return nil }
        airPodsChannelIndex = nil
        removeRouteObserver()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        stopOpenSegments()
        guard var current = take else { return nil }
        if paused, let index = current.pauseIntervals.indices.last {
            let old = current.pauseIntervals[index]
            current.pauseIntervals[index] = PauseInterval(
                hostStartSeconds: old.hostStartSeconds,
                hostEndSeconds: Self.hostSeconds() ?? old.hostEndSeconds
            )
        }
        current.finishedAt = Date()
        setActive(false)
        paused = false
        if let restorationFailure = restoreSession() {
            current.failure = [current.failure, "Audio session restoration failed: \(restorationFailure)"]
                .compactMap { $0 }
                .joined(separator: "; ")
        }
        take = current
        persistJournal(allowEmpty: true)
        if let persistedTake = take { current = persistedTake }
        let hasFrames = current.tracks.contains { $0.segments.contains { $0.frameCount > 0 } }
        guard hasFrames else {
            current.failure = RecorderError.noAudioWritten.localizedDescription
            take = current
            persistJournal(allowEmpty: true)
            updateStatus(current.failure ?? "Audio take failed")
            return current
        }
        updateStatus("AirPods audio take saved")
        return current
    }

    // MARK: - Audio engine and route changes

    private func configureEngine(channels: [InputChannel], discontinuity: String?) throws {
        guard !channels.isEmpty, let directory else { throw RecorderError.unsupportedRoute("No mapped microphone channels") }
        let newEngine = AVAudioEngine()
        let input = newEngine.inputNode
        let hardwareFormat = input.inputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw RecorderError.unsupportedRoute("Input node has no active channels")
        }
        sampleRate = hardwareFormat.sampleRate
        guard let audioUnit = input.audioUnit else { throw RecorderError.unsupportedRoute("Input AudioUnit is unavailable") }
        let channelMap = channels.map(\.globalChannel)
        guard channelMap.allSatisfy({ $0 >= 0 && $0 < Int32(hardwareFormat.channelCount) }),
              Set(channelMap).count == channelMap.count else {
            throw RecorderError.unsupportedRoute("Mapped channel indices do not fit the active input format")
        }
        let result = channelMap.withUnsafeBufferPointer { buffer in
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_ChannelMap,
                kAudioUnitScope_Input,
                1,
                buffer.baseAddress!,
                UInt32(buffer.count * MemoryLayout<Int32>.size)
            )
        }
        guard result == noErr else { throw RecorderError.unsupportedRoute("Channel map error \(result)") }
        var mappedReadback = [Int32](repeating: -2, count: channelMap.count)
        var mappedReadbackSize = UInt32(mappedReadback.count * MemoryLayout<Int32>.size)
        let readbackResult = mappedReadback.withUnsafeMutableBufferPointer { buffer in
            AudioUnitGetProperty(
                audioUnit,
                kAudioOutputUnitProperty_ChannelMap,
                kAudioUnitScope_Input,
                1,
                buffer.baseAddress!,
                &mappedReadbackSize
            )
        }
        guard readbackResult == noErr, mappedReadbackSize == UInt32(mappedReadback.count * MemoryLayout<Int32>.size),
              mappedReadback == channelMap else {
            throw RecorderError.unsupportedRoute("The active input did not retain the requested channel map")
        }

        var builtTracks: [Role: OpenTrack] = [:]
        var monoFormats: [Role: AVAudioFormat] = [:]
        for channel in channels {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: hardwareFormat.sampleRate, channels: 1) else {
                throw RecorderError.unsupportedRoute("Could not create mono track format")
            }
            monoFormats[channel.role] = format
            let number = nextSegmentNumber[channel.role, default: 0]
            nextSegmentNumber[channel.role] = number + 1
            let fileURL = directory.appendingPathComponent("\(channel.role.rawValue.lowercased())-\(String(format: "%04d", number)).caf")
            do {
                let file = try AVAudioFile(forWriting: fileURL, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                builtTracks[channel.role] = OpenTrack(role: channel.role, uid: channel.uid, url: fileURL, file: file, format: format, discontinuity: discontinuity)
            } catch {
                throw RecorderError.file(error.localizedDescription)
            }
        }
        // STABOPT1214 (REVIEW1111): mutate openTracks under writeLock to prevent data races with the audio tap.
        writeLock.lock()
        openTracks = builtTracks
        writeLock.unlock()

        guard let tapFormat = AVAudioFormat(standardFormatWithSampleRate: hardwareFormat.sampleRate, channels: AVAudioChannelCount(channels.count)) else {
            throw RecorderError.unsupportedRoute("Could not create mapped tap format")
        }
        // RELQA1121: a route that changes at this moment makes `installTap` raise an Objective-C exception
        // (format mismatch), which Swift cannot catch.
        var caught: NSError?
        let installed = SGRunCatchingObjCException({
            input.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { [weak self] buffer, time in
                self?.write(buffer: buffer, time: time, roles: channels.map(\.role))
            }
        }, &caught)
        guard installed else {
            throw RecorderError.engine(caught?.localizedDescription ?? "installTap")
        }
        do {
            try newEngine.start()
            engine = newEngine
        } catch {
            input.removeTap(onBus: 0)
            throw RecorderError.engine(error.localizedDescription)
        }
    }

    private func write(buffer: AVAudioPCMBuffer, time: AVAudioTime, roles: [Role]) {
        var shouldPersistJournal = false
        var shouldStopAfterFailure = false
        writeLock.lock()
        defer {
            writeLock.unlock()
            // STABOPT1214 (G8-4): run journal JSON encoding & atomic disk write off the audio tap and writeLock.
            if shouldStopAfterFailure {
                lifecycleQueue.async { [weak self] in self?.stopAfterWriteFailure() }
            } else if shouldPersistJournal {
                lifecycleQueue.async { [weak self] in self?.persistJournal(allowEmpty: true) }
            }
        }
        guard take?.failure == nil, !writeFailurePending, !pausedStorage else { return }
        guard let source = buffer.floatChannelData, let hostTime = Self.seconds(from: time) else { return }
        if hostTime - lastLevelHostSeconds >= 0.1, let handler = levelHandler, buffer.frameLength > 0 {
            lastLevelHostSeconds = hostTime
            // MICWGT2901: meter every recorded input (iPhone and AirPods) so each
            // source feeding the take has its own live card.
            for (index, role) in roles.enumerated() {
                let samples = UnsafeBufferPointer(start: source[index], count: Int(buffer.frameLength))
                var sumSquares: Float = 0
                var peak: Float = 0
                for sample in samples {
                    sumSquares += sample * sample
                    peak = max(peak, abs(sample))
                }
                let rms = (sumSquares / Float(samples.count)).squareRoot()
                handler(role, max(-80, 20 * log10(max(rms, 1e-6))), max(-80, 20 * log10(max(peak, 1e-6))))
            }
        }
        for (index, role) in roles.enumerated() {
            guard let track = openTracks[role], let destination = AVAudioPCMBuffer(pcmFormat: track.format, frameCapacity: buffer.frameLength),
                  let target = destination.floatChannelData?.pointee else { continue }
            destination.frameLength = buffer.frameLength
            target.update(from: source[index], count: Int(buffer.frameLength))
            do {
                try track.file.write(from: destination)
                if track.hostStartSeconds == nil { track.hostStartSeconds = hostTime }
                track.frameCount += Int64(buffer.frameLength)
                upsertSegment(for: track)
                if track.frameCount % Int64(sampleRate) < Int64(buffer.frameLength) { shouldPersistJournal = true }
            } catch {
                let failure = RecorderError.file(error.localizedDescription).localizedDescription
                mutateTake { $0.failure = failure }
                writeFailurePending = true
                updateStatus("AirPods audio file write error: \(error.localizedDescription)")
                shouldStopAfterFailure = true
                return
            }
        }
    }

    private func stopAfterWriteFailure() {
        writeLock.lock()
        let failurePending = writeFailurePending
        writeLock.unlock()
        guard active, failurePending else { return }
        stopEngineAndCloseSegments()
        persistJournal(allowEmpty: true)
    }

    private func upsertSegment(for open: OpenTrack) {
        guard let hostStartSeconds = open.hostStartSeconds, var current = take else { return }
        if let trackIndex = current.tracks.firstIndex(where: { $0.role == open.role }) {
            var track = current.tracks[trackIndex]
            if let segmentIndex = track.segments.firstIndex(where: { $0.fileURL == open.url }) {
                track.segments[segmentIndex].frameCount = open.frameCount
            } else {
                track.segments.append(Segment(fileURL: open.url, hostStartSeconds: hostStartSeconds, frameCount: open.frameCount, sampleRate: sampleRate, inputUID: open.uid, discontinuity: open.discontinuity))
            }
            current.tracks[trackIndex] = track
        } else {
            current.tracks.append(Track(role: open.role, inputUID: open.uid, segments: [Segment(fileURL: open.url, hostStartSeconds: hostStartSeconds, frameCount: open.frameCount, sampleRate: sampleRate, inputUID: open.uid, discontinuity: open.discontinuity)]))
        }
        take = current
    }

    private func stopOpenSegments() {
        writeLock.lock(); defer { writeLock.unlock() }
        for track in openTracks.values where track.frameCount > 0 { upsertSegment(for: track) }
        openTracks.removeAll()
    }

    private func stopEngineAndCloseSegments() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        stopOpenSegments()
    }

    private func currentChannelsForFrozenInputs() -> [InputChannel] {
        let session = AVAudioSession.sharedInstance()
        var result: [InputChannel] = []
        for channel in Self.routeChannels(session.currentRoute.inputs) {
            if channel.role == .AirPods, channel.uid == bluetoothUID, !bluetoothDisconnected { result.append(channel) }
            if channel.role == .iPhone, let builtInUID, channel.uid == builtInUID { result.append(channel) }
        }
        return result.sorted { $0.role.rawValue < $1.role.rawValue }
    }

    private func installRouteObserver() {
        removeRouteObserver()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] _ in
            // AIRSTALL1108: this handler reads AVAudioSession, which must stay off the main thread.
            self?.lifecycleQueue.async { [weak self] in self?.handleRouteChange() }
        }
    }

    private func handleRouteChange() {
        guard active, take?.failure == nil else { return }
        let newInputs = AVAudioSession.sharedInstance().currentRoute.inputs
        let btPresent = newInputs.contains { $0.uid == bluetoothUID && Self.isBluetoothMicrophone($0) }
        if !btPresent {
            bluetoothDisconnected = true
            routeChangePendingReason = "bluetoothDisconnected"
        } else if bluetoothDisconnected {
            updateStatus("AirPods reconnected. They can be used in the next take.")
        }
        guard !paused else {
            if bluetoothDisconnected {
                updateStatus("AirPods disconnected. Resuming will continue recording with the iPhone microphone.")
            }
            persistJournal(allowEmpty: true)
            return
        }
        if bluetoothDisconnected, let builtInUID,
           !newInputs.contains(where: { $0.uid == builtInUID }),
           let builtIn = AVAudioSession.sharedInstance().availableInputs?.first(where: { $0.uid == builtInUID }) {
            do { try AVAudioSession.sharedInstance().setPreferredInput(builtIn) }
            catch {
                // Non-fatal: a failure flag would drop all later audio. The empty-channel guard below still fails the take.
                updateStatus("Built-in microphone recovery failed: \(error.localizedDescription)")
            }
        }
        let channels = currentChannelsForFrozenInputs()
        guard !channels.isEmpty else {
            mutateTake { $0.failure = "No microphone input remains after AirPods disconnection; video is preserved." }
            updateStatus("The AirPods microphone disconnected. Video recording continues.")
            routeChangePendingReason = "bluetoothDisconnected"
            stopEngineAndCloseSegments()
            persistJournal(allowEmpty: true)
            return
        }
        let oldReason = routeChangePendingReason ?? (btPresent ? "audioRouteChanged" : "bluetoothDisconnected")
        stopEngineAndCloseSegments()
        do {
            try configureEngine(channels: channels, discontinuity: oldReason)
            routeChangePendingReason = nil
            if bluetoothDisconnected && btPresent {
                updateStatus("AirPods reconnected. They can be used in the next take.")
            } else {
                updateStatus(btPresent && channels.count > 1
                    ? "Recording the iPhone and AirPods inputs separately."
                    : "AirPods disconnected. Continuing on the iPhone microphone track.")
            }
        } catch {
            routeChangePendingReason = "engineReconfigurationFailed"
            mutateTake { $0.failure = "Microphone recovery failed: " + error.localizedDescription }
            updateStatus("The input could not be resumed after the audio route change: \(error.localizedDescription)")
        }
        persistJournal(allowEmpty: true)
    }

    // MARK: - Session and journal

    private func restoreSession() -> String? {
        let session = AVAudioSession.sharedInstance()
        guard let savedSession else { return nil }
        var restorationErrors: [String] = []
        if session.category != savedSession.category || session.mode != savedSession.mode
            || session.categoryOptions != savedSession.options {
            do {
                try session.setCategory(savedSession.category, mode: savedSession.mode, options: savedSession.options)
            } catch {
                restorationErrors.append("session category: \(error.localizedDescription)")
            }
        }
        let preferredInput = savedSession.preferredInput.flatMap { saved in
            session.availableInputs?.first(where: { $0.uid == saved.uid })
        }
        // A physically disconnected prior port cannot be restored. Let the system
        // select an available input; this is an expected route change, not lost audio.
        if session.preferredInput?.uid != preferredInput?.uid {
            do {
                try session.setPreferredInput(preferredInput)
            } catch {
                restorationErrors.append("preferred input: \(error.localizedDescription)")
            }
        }
        self.savedSession = nil
        return restorationErrors.isEmpty ? nil : restorationErrors.joined(separator: "; ")
    }

    private func persistJournal(allowEmpty: Bool) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard let currentTake = take, let journalURL, allowEmpty || !currentTake.tracks.isEmpty else { return }
        do {
            let data = try JSONEncoder.airPodsEncoder.encode(currentTake)
            let temporary = journalURL.appendingPathExtension("partial")
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: journalURL.path) {
                _ = try FileManager.default.replaceItemAt(journalURL, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: journalURL)
            }
        } catch {
            let failure = "Journal write failed: \(error.localizedDescription)"
            mutateTake { $0.failure = failure }
            writeFailurePending = true
            updateStatus("AirPods take journal save error: \(error.localizedDescription)")
            lifecycleQueue.async { [weak self] in self?.stopAfterWriteFailure() }
        }
    }

    private func beginTake(mode: StartMode) {
        take = AirPodsAudioTake(version: 1, createdAt: Date(), mode: mode, fallbackReason: nil, tracks: [], pauseIntervals: [], finishedAt: nil, failure: nil)
        setActive(true)
    }

    private func mutateTake(_ mutation: (inout AirPodsAudioTake) -> Void) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard var current = takeStorage else { return }
        mutation(&current)
        takeStorage = current
    }

    private func setActive(_ value: Bool) {
        stateLock.lock(); defer { stateLock.unlock() }
        active = value
    }

    private func updateStatus(_ message: String) {
        stateLock.lock()
        statusStorage = message
        let handler = statusHandlerStorage
        stateLock.unlock()
        if let handler { DispatchQueue.main.async { handler(message) } }
    }

    private func removeRouteObserver() {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
    }

    private static func routeChannels(_ ports: [AVAudioSessionPortDescription]) -> [InputChannel] {
        var globalIndex: Int32 = 0
        var descriptors: [AudioInputDescriptor] = []
        for port in ports {
            let portChannels = port.channels ?? []
            let kind: AudioInputKind
            switch port.portType {
            case .builtInMic: kind = .builtIn
            case .bluetoothHFP: kind = .bluetoothHFP
            case .bluetoothLE: kind = .bluetoothLE
            default: kind = .other
            }
            let channels = portChannels.enumerated().map { offset, channel in
                AudioInputChannel(index: Int(globalIndex) + offset, name: channel.channelName)
            }
            descriptors.append(AudioInputDescriptor(id: port.uid, kind: kind, channels: channels))
            globalIndex += Int32(portChannels.count)
        }
        let resolution = AudioRoutingPolicy.resolve(inputs: descriptors, dualInputSupported: true)
        return resolution.tracks.compactMap { track in
            guard let roleChannel = track.channels.first,
                  let channel = Int32(exactly: roleChannel.index) else { return nil }
            let role: Role = track.role == .builtInMicrophone ? .iPhone : .AirPods
            return InputChannel(role: role, uid: track.inputID, globalChannel: channel)
        }
    }

    private static func bluetoothInputs(in ports: [AVAudioSessionPortDescription]) -> [AVAudioSessionPortDescription] {
        ports.filter(isBluetoothMicrophone)
    }

    private static func isBluetoothMicrophone(_ port: AVAudioSessionPortDescription) -> Bool {
        port.portType == .bluetoothHFP || port.portType == .bluetoothLE
    }

    /// AIRSID2901 probe: everything the active route exposes about the Bluetooth microphone,
    /// to check on-device whether any field identifies the left/right bud.
    static func bluetoothRouteProbeFields() -> [String: String] {
        let route = AVAudioSession.sharedInstance().currentRoute
        guard let port = route.inputs.first(where: isBluetoothMicrophone) else { return ["bt_input": "none"] }
        var fields: [String: String] = [
            "port_type": port.portType.rawValue,
            // REVCOD2901: the port name embeds the owner's name and the UID is a
            // Bluetooth address; log only the product part of the name.
            "port_model": Self.productName(fromPortName: port.portName),
            "channels": (port.channels ?? []).map {
                "\($0.channelNumber):\(Self.productName(fromPortName: $0.channelName, unknown: $0.channelName)):label=\($0.channelLabel)"
            }.joined(separator: "|"),
            "data_sources": (port.dataSources ?? []).map {
                "\($0.dataSourceID):\($0.dataSourceName):\($0.location?.rawValue ?? "-"):\($0.orientation?.rawValue ?? "-")"
            }.joined(separator: "|"),
            "selected_source": port.selectedDataSource.map { "\($0.dataSourceName):\($0.orientation?.rawValue ?? "-")" } ?? "none",
            "outputs": route.outputs.map { "\($0.portType.rawValue):\(Self.productName(fromPortName: $0.portName, unknown: Self.isBluetoothOutput($0) ? "bluetooth" : $0.portName)):ch=\($0.channels?.count ?? 0)" }.joined(separator: "|")
        ]
        if #available(iOS 26.0, *), let ext = port.bluetoothMicrophoneExtension {
            fields["hq_recording"] = "\(ext.highQualityRecording.isSupported)/\(ext.highQualityRecording.isEnabled)"
            fields["far_field"] = "\(ext.farFieldCapture.isSupported)/\(ext.farFieldCapture.isEnabled)"
        }
        return fields
    }

    /// "Owner's AirPods Pro" -> "AirPods Pro"; names without a known product
    /// token return `unknown` (channel names keep their raw value so a
    /// "Left"/"Right" label, the thing AIRSID2901 probes for, survives).
    /// AIRNAME1107: only the product and one known model word are kept, so a name that puts the owner
    /// after the product ("AirPods de Marie", "AirPods Pro von Max") no longer reaches the log.
    static func productName(fromPortName name: String, unknown: String = "bluetooth") -> String {
        let modelWords: Set<String> = ["pro", "max", "2", "3", "4", "fit", "studio", "solo", "flex"]
        for product in ["Powerbeats", "AirPods", "Beats"] {
            if let range = name.range(of: product, options: .caseInsensitive) {
                let next = name[range.upperBound...].split(separator: " ").first.map(String.init)
                guard let next, modelWords.contains(next.lowercased()) else { return product }
                return product + " " + next
            }
        }
        return unknown
    }

    private static func isBluetoothOutput(_ port: AVAudioSessionPortDescription) -> Bool {
        [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(port.portType)
    }

    private static func seconds(from time: AVAudioTime) -> Double? {
        guard time.isHostTimeValid else { return nil }
        let hostTime = CMClockMakeHostTimeFromSystemUnits(time.hostTime)
        guard hostTime.isValid else { return nil }
        return hostTime.seconds
    }

    private static func hostSeconds() -> Double? {
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        return time.isValid ? time.seconds : nil
    }
}

private extension JSONEncoder {
    static var airPodsEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}
