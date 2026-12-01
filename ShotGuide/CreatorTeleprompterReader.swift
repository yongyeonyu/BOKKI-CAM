import CameraUI
import CameraOverlayKit
import SwiftUI
import UIKit

// PRMKAR1003: keep the selected passage centered while its timed characters fill progressively.
struct CreatorTeleprompterReader: View {
    let script: String
    let fontSize: Double
    let secondsPerCharacter: Double
    /// VOICEFOLLOW1116: while recording, move with the speaker instead of the timed cadence.
    let followsVoice: Bool
    let textColor: Color
    let isRecording: Bool
    /// RELQA1121: a paused take (Single Sensor Creator) holds the timed reader too.
    var isRecordingPaused = false
    let isPreparingRecording: Bool
    let onEdit: () -> Void
    let onOpenFile: () -> Void
    let onSettings: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var plan: TeleprompterReadingPlan?
    @State private var playback = TeleprompterPlayback()
    @State private var schedulerMetrics = SchedulerMetrics()
    @State private var documentCache: DocumentCache?
    @State private var scheduleRevision = 0
    @State private var planGeneration = 0
    @State private var intervalStarted: TimeInterval?
    @State private var recordingStartPending = false
    @State private var glyphWipes: [Int: GlyphWipe] = [:]
    @State private var voiceFollower = CreatorVoiceFollower()
    @State private var voiceAligner: TeleprompterVoiceAligner?
    @State private var voiceLead = TeleprompterVoiceLead()
    /// Source offset the reader last showed while following the voice (it only moves back on a re-read).
    @State private var voiceShownOffset = 0
    /// After a manual move the recognizer's unfinished phrase still holds the words said at the old
    /// spot; results are ignored until that phrase is final so they cannot pull the reader back.
    @State private var voiceSkipsUntilFinal = false
    /// The last result was a phrase still being spoken.
    @State private var voicePhraseOpen = false
    @State private var voicePaused = false

    private let visibleLineCount = 5
    private var readerActive: Bool { !isPreparingRecording || isRecording }
    /// The recording is driven by speech: the timer stays off and recognized words move the reader.
    /// Falls back to the timed cadence when the iPhone's language has no on-device speech model.
    private var voiceMode: Bool { followsVoice && isRecording && voiceFollower.state != .unavailable }
    private var voiceFollowing: Bool { voiceMode && !voicePaused }

    private struct DocumentCache: Sendable {
        let script: String
        let document: TeleprompterDocument
        /// VOICEFOLLOW1116: built with the document off the main thread (about 10 ms for 20k characters
        /// on iPhone 11 Pro); the reader only moves its cursor.
        let aligner: TeleprompterVoiceAligner

        init(script: String) {
            self.script = script
            document = TeleprompterDocument(script: script)
            aligner = TeleprompterVoiceAligner(document: document)
        }
    }

    private struct GlyphWipe: Sendable {
        let prefixWidths: [CGFloat]
        let renderedWidth: CGFloat
    }

    private struct ScheduleKey: Equatable {
        let playback: TeleprompterPlayback
        let revision: Int
        let active: Bool
    }

    private struct PlanKey: Equatable {
        let script: String
        let columns: Int
        let fontSize: Double
        let secondsPerCharacter: Double
    }

    private struct WipeKey: Equatable {
        let generation: Int
        let index: Int
        let fontSize: Double
        let width: CGFloat
    }

    @MainActor private final class SchedulerMetrics {
        let started = ProcessInfo.processInfo.systemUptime
        var wakeups = 0
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)
            let footerHeight: CGFloat = 52
            let availableReadingHeight = max(CGFloat(visibleLineCount), height - footerHeight * 2)
            let rowHeight = max(1, min(fontSize * 1.25, availableReadingHeight / CGFloat(visibleLineCount)))
            let readingHeight = rowHeight * CGFloat(visibleLineCount)
            let readingFontSize = min(fontSize, max(8, rowHeight / 1.25))
            let readingWidth = max(1, width - 104)
            let key = PlanKey(script: script,
                              columns: max(1, Int(readingWidth / max(readingFontSize, 1))),
                              fontSize: readingFontSize,
                              secondsPerCharacter: secondsPerCharacter)
            let passages = plan?.passages ?? []

            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.white.opacity(0.06))
                    .frame(width: readingWidth + 16, height: rowHeight)
                    .position(x: width / 2, y: height / 2)
                    .allowsHitTesting(false)

                if passages.indices.contains(playback.index) {
                    TimelineView(.periodic(from: .now, by: playback.isPlaying && scenePhase == .active && readerActive ? 0.05 : 3600)) { _ in
                        let now = ProcessInfo.processInfo.systemUptime
                        let elapsed = playback.isFinished ? passages[playback.index].duration
                            : playback.elapsed + (playback.isPlaying && scenePhase == .active && readerActive
                                ? max(0, now - (intervalStarted ?? now)) : 0)
                        VStack(spacing: 0) {
                            ForEach(-2...2, id: \.self) { offset in
                                let index = playback.index + offset
                                if passages.indices.contains(index) {
                                    passageRow(passages[index], isCurrent: offset == 0,
                                               font: readingFontSize, height: rowHeight,
                                               elapsed: offset == 0 ? elapsed : 0,
                                               width: readingWidth, wipe: glyphWipes[index])
                                        .accessibilityIdentifier(offset == 0 ? "shotguide.creator.reader.current"
                                            : "shotguide.creator.reader.line.\(offset)")
                                } else {
                                    Color.clear.frame(height: rowHeight).accessibilityHidden(true)
                                }
                            }
                        }
                        .frame(width: readingWidth, height: readingHeight)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
                            guard abs(drag.translation.height) > abs(drag.translation.width), !passages.isEmpty else { return }
                            let distance = min(5, max(1, Int((abs(drag.translation.height) / max(28, rowHeight)).rounded())))
                            settleInterval()
                            moveToLine(by: drag.translation.height < 0 ? distance : -distance,
                                       count: passages.count, startImmediately: false,
                                       action: drag.translation.height < 0 ? "swipe_next" : "swipe_previous")
                        })
                        .onTapGesture(count: 2) {
                            if !isRecording && !isPreparingRecording { settleInterval(); playback.pause(); onEdit() }
                        }
                    }
                    .position(x: width / 2, y: height / 2)

                    Text(voiceFollowing
                         ? "\(Image(systemName: voiceFollower.state == .listening ? "waveform" : "ellipsis")) \(playback.index + 1) / \(passages.count)"
                         : "\(playback.index + 1) / \(passages.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(textColor.opacity(0.7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 5)
                        .accessibilityIdentifier("shotguide.creator.reader.progress")
                        .accessibilityLabel("\(playback.index + 1) / \(passages.count)")
                        .allowsHitTesting(false)
                } else {
                    Text(script.isEmpty ? cameraUIString("camera.creator.prompt") : script)
                        .font(.system(size: readingFontSize, weight: .semibold, design: .rounded))
                        .foregroundStyle(textColor.opacity(0.68))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: readingWidth, height: rowHeight)
                        .position(x: width / 2, y: height / 2)
                }

                VStack(spacing: 0) { previousButton; nextButton }
                    .position(x: 22, y: height / 2)
                VStack(spacing: 0) { previousRightButton; nextRightButton }
                    .position(x: width - 22, y: height / 2)

                controls()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .frame(width: width, height: height)
            .task(id: key) {
                let preparationStarted = ProcessInfo.processInfo.systemUptime
                let cached = documentCache?.script == key.script ? documentCache : nil
                let lineCount = 1
                let prepared = await Task.detached(priority: .userInitiated) {
                    let cache = cached ?? DocumentCache(script: key.script)
                    let result = TeleprompterReadingPlan(document: cache.document,
                                                         charactersPerLine: key.columns,
                                                         visibleLines: lineCount,
                                                         secondsPerCharacter: key.secondsPerCharacter)
                    return (cache, result)
                }.value
                guard !Task.isCancelled else { return }
                settleInterval()
                let oldPassages = plan?.passages ?? []
                let position = documentCache?.script == key.script ? playback.position(in: oldPassages) : nil
                let wasPlaying = playback.isPlaying
                let wasFinished = playback.isFinished
                let (cache, result) = prepared
                documentCache = cache
                glyphWipes = [:]
                CameraDiagnostics.shared.record("creator_prompter_plan_ready", fields: [
                    "passage_count": String(result.passages.count),
                    "previous_index": String(playback.index),
                    "columns": String(key.columns), "lines": String(lineCount),
                    "document_reused": String(cached != nil),
                    "preparation_ms": String((ProcessInfo.processInfo.systemUptime - preparationStarted) * 1000)
                ])
                plan = result
                planGeneration += 1
                if let position {
                    playback.restore(position: position, in: result.passages, playing: wasPlaying || wasFinished)
                    if wasFinished { playback.advance(by: 1, passages: result.passages) }
                    if voiceMode { playback.pause() }
                } else {
                    playback.restart(playing: false)
                }
                if recordingStartPending && isRecording {
                    startCurrentLine(count: result.passages.count)
                    recordingStartPending = false
                }
                scheduleRevision += 1
            }
            .task(id: WipeKey(generation: planGeneration, index: playback.index,
                              fontSize: readingFontSize, width: readingWidth)) {
                guard let passages = plan?.passages, !passages.isEmpty else { glyphWipes = [:]; return }
                let first = max(0, playback.index - 2)
                let last = min(passages.count - 1, playback.index + 2)
                let visiblePassages = Array(passages[first...last].enumerated().map { (first + $0.offset, $0.element) })
                let fontSize = readingFontSize
                let availableWidth = readingWidth
                let wipes = await Task.detached(priority: .userInitiated) {
                    let semibold = UIFont.systemFont(ofSize: CGFloat(fontSize), weight: .semibold)
                    let rounded = UIFont(descriptor: semibold.fontDescriptor.withDesign(.rounded) ?? semibold.fontDescriptor,
                                        size: CGFloat(fontSize))
                    var result: [Int: GlyphWipe] = [:]
                    for (index, passage) in visiblePassages {
                        let visibleCues = passage.cues.indices.filter {
                            !passage.cues[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }
                        let firstVisible = visibleCues.first ?? passage.cues.endIndex
                        let lastVisible = visibleCues.last ?? (passage.cues.startIndex - 1)
                        var prefix = ""
                        var widths = Array(repeating: CGFloat.zero, count: passage.cues.count + 1)
                        for cueIndex in passage.cues.indices {
                            if cueIndex >= firstVisible && cueIndex <= lastVisible { prefix += passage.cues[cueIndex].text }
                            widths[cueIndex + 1] = (prefix as NSString).size(withAttributes: [.font: rounded]).width
                        }
                        let measuredWidth = widths.last ?? 0
                        let scale = measuredWidth > availableWidth ? max(0.75, availableWidth / measuredWidth) : 1
                        result[index] = GlyphWipe(prefixWidths: widths.map { $0 * scale }, renderedWidth: measuredWidth * scale)
                    }
                    return result
                }.value
                guard !Task.isCancelled else { return }
                glyphWipes = wipes
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.creator.reader")
        .accessibilityValue(playback.isFinished ? "Finished"
            : (voiceFollowing ? "Following Voice" : (playback.isPlaying ? "Playing" : "Paused")))
        .task(id: "\(followsVoice)\(script.count)") {
            // Fetch the speech model for the script's language before the first take, not during it.
            if followsVoice { await CreatorVoiceFollower.prepareModel(script: script) }
        }
        .task(id: voiceFollowing) {
            // VOICELEAD1120: recognition results come in bursts about a second apart; between them the
            // line keeps moving at the speaker's measured pace (the lead caps how far).
            while voiceFollowing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                applyVoiceLead(reread: false)
            }
        }
        .onChange(of: voiceFollower.state) { _, state in
            // No model for this language: the take continues on the timed cadence from where it is.
            if state == .unavailable, isRecording, let plan, !voicePaused {
                intervalStarted = nil
                playback.startCurrentLine(count: plan.passages.count)
                scheduleRevision += 1
                recordAction("voice_unavailable_timed")
            }
        }
        .task(id: ScheduleKey(playback: playback, revision: scheduleRevision, active: scenePhase == .active)) {
            guard scenePhase == .active, readerActive,
                  let duration = playback.remainingDuration(in: plan?.passages ?? []) else { return }
            intervalStarted = ProcessInfo.processInfo.systemUptime
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            guard !Task.isCancelled else { return }
            schedulerMetrics.wakeups += 1
            settleInterval()
        }
        .onAppear {
            if isPreparingRecording { settleInterval(); playback.pause() }
            if isRecording {
                if let plan { startCurrentLine(count: plan.passages.count) }
                else { recordingStartPending = true }
            }
        }
        .onChange(of: isPreparingRecording) { _, preparing in
            if preparing && !isRecording { settleInterval(); playback.pause() }
            scheduleRevision += 1
        }
        .onChange(of: isRecordingPaused) { _, paused in
            guard isRecording else { return }
            settleInterval()
            if paused {
                playback.pause()
            } else if !voiceMode, let plan {
                startCurrentLine(count: plan.passages.count)
            }
            scheduleRevision += 1
        }
        .onChange(of: isRecording) { _, recording in
            settleInterval()
            if recording {
                recordingStartPending = true
                if let plan { startCurrentLine(count: plan.passages.count) }
                if plan != nil { recordingStartPending = false }
            } else {
                playback.pause()
                recordingStartPending = false
                stopVoice()
            }
            scheduleRevision += 1
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { settleInterval(); playback.pause(); scheduleRevision += 1 }
        }
        .onDisappear { intervalStarted = nil; playback.pause(); stopVoice() }
    }

    private func passageRow(_ passage: TeleprompterPassage, isCurrent: Bool,
                            font: Double, height: CGFloat, elapsed: TimeInterval, width: CGFloat,
                            wipe: GlyphWipe?) -> some View {
        let progress = passage.progress(at: elapsed)
        let maskWidth: CGFloat = {
            guard isCurrent, let wipe else { return 0 }
            let completed = min(progress.completedCharacterCount, passage.cues.count)
            var value = wipe.prefixWidths[min(completed, wipe.prefixWidths.count - 1)]
            if let active = progress.activeCharacterIndex,
               passage.cues.indices.contains(active),
               active + 1 < wipe.prefixWidths.count {
                let begin = wipe.prefixWidths[active]
                let end = wipe.prefixWidths[active + 1]
                value = begin + (end - begin) * progress.activeCharacterFraction
            }
            if playback.isFinished, plan.map({ playback.index == $0.passages.count - 1 }) == true {
                value = wipe.renderedWidth
            }
            return min(width, max(0, value))
        }()
        return Text(passage.text)
        .foregroundStyle(textColor.opacity(isCurrent ? 0.42 : 0.46))
        .overlay(alignment: .leading) {
            if isCurrent {
                GeometryReader { geometry in
                    Text(passage.text)
                        .foregroundStyle(textColor)
                        .frame(width: geometry.size.width, height: height, alignment: .leading)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: maskWidth)
                        }
                        .accessibilityHidden(true)
                }
            }
        }
        .font(.system(size: font, weight: isCurrent ? .semibold : .regular, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(width: max(1, width), height: height, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(passage.text)
        .accessibilityValue(isCurrent ? karaokeValue(for: passage, elapsed: elapsed) : "")
    }

    private func karaokeValue(for passage: TeleprompterPassage, elapsed: TimeInterval) -> String {
        let progress = passage.progress(at: elapsed)
        let activeFraction = progress.activeCharacterIndex == nil ? 0 : progress.activeCharacterFraction
        return String(format: "%.2f / %d", Double(progress.completedCharacterCount) + activeFraction, passage.cues.count)
    }

    private func settleInterval() {
        guard let started = intervalStarted else { return }
        intervalStarted = nil
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - started)
        playback.advance(by: elapsed, passages: plan?.passages ?? [])
    }

    private func startCurrentLine(count: Int) {
        guard count > 0 else { recordingStartPending = true; return }
        recordingStartPending = false
        intervalStarted = nil
        playback.startCurrentLine(count: count)
        if followsVoice && isRecording { startVoice() }
        scheduleRevision += 1
        recordAction("recording_start_current_line")
    }

    // MARK: VOICEFOLLOW1116

    private func startVoice() {
        voicePaused = false
        guard voiceFollower.state != .unavailable else { return }
        // The timer stays off; the reader waits on the current line until speech moves it.
        playback.pause()
        resyncVoice(skippingCurrentPhrase: false)
        voiceFollower.onTranscript = { text, isFinal in handleTranscript(text, isFinal: isFinal) }
        voiceFollower.start(script: script)
        recordAction("voice_start")
    }

    private func stopVoice() {
        voiceFollower.onTranscript = nil
        voiceFollower.stop()
        voiceAligner = nil
        voicePaused = false
        voiceSkipsUntilFinal = false
        voicePhraseOpen = false
    }

    /// Re-anchor the speech cursor at the start of the line on screen (after a manual move or resume).
    private func resyncVoice(skippingCurrentPhrase: Bool = true) {
        voiceSkipsUntilFinal = skippingCurrentPhrase && voicePhraseOpen
        guard var aligner = documentCache?.aligner, let passages = plan?.passages,
              passages.indices.contains(playback.index) else { voiceAligner = nil; return }
        aligner.reset(to: passages[playback.index].sourceRange.lowerBound)
        voiceAligner = aligner
        voiceLead.reset(to: aligner.sourceOffset)
        voiceShownOffset = aligner.sourceOffset
    }

    private func handleTranscript(_ text: String, isFinal: Bool) {
        voicePhraseOpen = !isFinal
        guard voiceFollowing, var aligner = voiceAligner, let passages = plan?.passages, !passages.isEmpty else { return }
        if voiceSkipsUntilFinal {
            if isFinal { voiceSkipsUntilFinal = false }
            return
        }
        let moved = aligner.update(transcript: text, isFinal: isFinal)
        voiceAligner = aligner
        // VOICELEAD1120: show where the speaker is now, not where recognition was a second ago. Every
        // result and a 0.2 s tick re-evaluate the lead, so the line also moves between recognized words.
        let reread = moved.map { voiceLead.observe(offset: $0, at: ProcessInfo.processInfo.systemUptime) } ?? false
        applyVoiceLead(reread: reread)
    }

    private func applyVoiceLead(reread: Bool) {
        guard voiceFollowing, voiceAligner != nil, let passages = plan?.passages, !passages.isEmpty else { return }
        let shown = voiceLead.displayOffset(at: ProcessInfo.processInfo.systemUptime, in: passages)
        guard shown > 0, reread || shown > voiceShownOffset else { return }
        voiceShownOffset = shown
        let previousIndex = playback.index
        intervalStarted = nil
        playback.restore(position: TeleprompterReadingPosition(sourceOffset: shown - 1, characterFraction: 1),
                         in: passages, playing: false)
        if playback.index != previousIndex {
            recordAction("voice_line", extra: ["recognized_offset": String(voiceLead.recognizedOffset),
                                               "shown_offset": String(shown)])
        }
    }

    private func moveToLine(by delta: Int, count: Int, startImmediately: Bool, action: String) {
        guard count > 0 else { return }
        intervalStarted = nil
        let wasPlaying = playback.isPlaying
        playback.move(by: delta, count: count, preservingPlayback: wasPlaying)
        if voiceMode {
            resyncVoice()
        } else if startImmediately && readerActive {
            playback.startCurrentLine(count: count)
        }
        scheduleRevision += 1
        recordAction(action)
    }

    private func recordAction(_ id: String, extra: [String: String] = [:]) {
        CameraDiagnostics.shared.record("creator_prompter_action", fields: [
            "action": id, "passage_index": String(playback.index),
            "passage_count": String(plan?.passages.count ?? 0), "playing": String(playback.isPlaying),
            "scheduler_wakeups": String(schedulerMetrics.wakeups),
            "reader_elapsed_seconds": String(ProcessInfo.processInfo.systemUptime - schedulerMetrics.started)
        ].merging(extra) { _, new in new })
    }

    @ViewBuilder
    private func controls() -> some View {
        HStack(spacing: 0) {
            restartButton
            Spacer(minLength: 0)
            // PRMJMP1003: boundary navigation stays paused; only Play resumes it.
            // FIX26-1028 (#16): the top/bottom jumps sit clear of the play button.
            HStack(spacing: 28) {
                firstButton
                playButton
                lastButton
            }
            Spacer(minLength: 0)
            // PRMMNU1028: settings and the pencil menu (edit, open file) sit together.
            HStack(spacing: 4) {
                settingsButton
                editMenu
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func control(_ title: String, symbol: String, id: String, disabled: Bool = false,
                         play: Bool = false, action: @escaping () -> Void) -> some View {
        let isArrow = id.hasPrefix("previous") || id.hasPrefix("next") || id == "first" || id == "last"
        return Button {
            action()
            scheduleRevision += 1
            recordAction(id)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: play ? 30 : 19, weight: .semibold))
                .frame(width: play ? 52 : 44, height: play ? 52 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? Color(white: 0.6)
                         : (isArrow && playback.isPlaying && readerActive ? .yellow : textColor))
        .background {
            if isArrow {
                Circle().fill(Color(white: disabled ? 0.34 : 0.18))
            } else if play {
                Circle().fill(BokkiColors.backdropStrong.color)
            }
        }
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier("shotguide.creator.reader.\(id)")
        .disabled(disabled)
    }

    // FINREV1003: both rails share the same bounds, playback and navigation policy.
    private func lineNavigationButton(previous: Bool, right: Bool = false) -> some View {
        let baseID = previous ? "previous" : "next"
        let count = plan?.passages.count ?? 0
        return control(previous ? "Previous Sentence" : "Next Sentence",
                       symbol: previous ? "chevron.up" : "chevron.down",
                       id: baseID + (right ? ".right" : ""),
                       disabled: previous ? playback.index <= 0 : playback.index + 1 >= count) {
            settleInterval()
            moveToLine(by: previous ? -1 : 1, count: count, startImmediately: true,
                       action: baseID + (right ? "_right" : ""))
        }
    }

    private var previousButton: some View { lineNavigationButton(previous: true) }
    private var nextButton: some View { lineNavigationButton(previous: false) }
    private var previousRightButton: some View { lineNavigationButton(previous: true, right: true) }
    private var nextRightButton: some View { lineNavigationButton(previous: false, right: true) }

    private var playButton: some View {
        let running = voiceMode ? !voicePaused : playback.isPlaying
        return control(running ? "Pause Prompter" : "Play Prompter",
                symbol: running ? "pause.fill" : "play.fill", id: "play",
                disabled: (isPreparingRecording && !isRecording) || plan?.passages.isEmpty != false, play: true) {
            if voiceMode {
                // Pause stops following the speaker; resume picks up at the line on screen.
                voicePaused.toggle()
                if !voicePaused { resyncVoice() }
            } else if playback.isPlaying {
                settleInterval()
                playback.pause()
            } else {
                playback.toggle()
            }
        }
    }

    private func jumpToBoundary(last: Bool) {
        let count = plan?.passages.count ?? 0
        guard count > 0 else { return }
        intervalStarted = nil
        recordingStartPending = false
        let target = last ? count - 1 : 0
        playback.move(by: target - playback.index, count: count)
        if voiceMode { resyncVoice() }
    }

    private var firstButton: some View {
        control(String(localized: "Go to First Line"), symbol: "arrow.up.to.line", id: "first",
                disabled: !readerActive || plan?.passages.isEmpty != false) {
            jumpToBoundary(last: false)
        }
    }

    private var lastButton: some View {
        control(String(localized: "Go to Last Line"), symbol: "arrow.down.to.line", id: "last",
                disabled: !readerActive || plan?.passages.isEmpty != false) {
            jumpToBoundary(last: true)
        }
    }

    private var restartButton: some View {
        control("Restart Prompter", symbol: "arrow.counterclockwise", id: "restart") {
            intervalStarted = nil
            playback.restart(playing: false)
            // RELQA1121: without this the voice cursor stayed on the old line and the next recognized
            // word (or the 0.2 s lead tick) put that line back.
            if voiceMode { resyncVoice() }
        }
    }

    private var settingsButton: some View {
        control("Display Settings", symbol: "gearshape", id: "settings", disabled: isRecording || isPreparingRecording) {
            settleInterval()
            playback.pause()
            onSettings()
        }
    }

    private var editMenu: some View {
        CreatorPromptEditMenu(textColor: textColor, disabled: isRecording || isPreparingRecording,
            onEdit: { settleInterval(); playback.pause(); onEdit(); recordAction("edit") },
            onOpenFile: { settleInterval(); playback.pause(); onOpenFile(); recordAction("open_file") })
    }
}
