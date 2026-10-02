import CameraOverlayKit
import SwiftUI

// PRMCEN1002: a centered reading surface; capture and script editing stay outside.
struct CreatorTeleprompterReader: View {
    let script: String
    let fontSize: Double
    let speed: Double
    let textColor: Color
    let isRecording: Bool
    let onEdit: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var plan: TeleprompterReadingPlan?
    @State private var playback = TeleprompterPlayback()
    @State private var schedulerMetrics = SchedulerMetrics()
    @State private var documentCache: DocumentCache?
    @State private var scheduleRevision = 0
    @State private var intervalStarted: TimeInterval?

    private struct DocumentCache: Sendable {
        let script: String
        let document: TeleprompterDocument
    }

    private struct ScheduleKey: Equatable {
        let playback: TeleprompterPlayback
        let revision: Int
        let active: Bool
    }

    @MainActor private final class SchedulerMetrics {
        let started = ProcessInfo.processInfo.systemUptime
        var wakeups = 0
    }

    private struct PlanKey: Equatable {
        let script: String
        let columns: Int
        let lines: Int
        let fontSize: Double
        let speed: Double
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 260
            let footerHeight: CGFloat = compact ? 88 : 44
            let readingHeight = max(20, proxy.size.height - 2 * footerHeight - 16)
            // Keep the saved font preference, but fit large text into a short landscape strip.
            let rowHeight = readingHeight / 5
            let readingFontSize = min(fontSize, max(8, rowHeight / 1.25))
            let lines = 1
            let key = PlanKey(script: script,
                              columns: max(1, Int((proxy.size.width - 40) / max(readingFontSize, 1))),
                              lines: lines, fontSize: readingFontSize, speed: speed)
            let passages = plan?.passages ?? []
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.white.opacity(0.06))
                    .frame(width: max(1, proxy.size.width - 16), height: rowHeight)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .allowsHitTesting(false)
                if passages.indices.contains(playback.index) {
                    VStack(spacing: 0) {
                        ForEach(-2...2, id: \.self) { offset in
                            let index = playback.index + offset
                            if passages.indices.contains(index) {
                                Text(passages[index].text)
                                    .font(.system(size: readingFontSize,
                                                  weight: offset == 0 ? .semibold : .regular, design: .rounded))
                                    .foregroundStyle(textColor.opacity(offset == 0 ? 1 : (abs(offset) == 1 ? 0.65 : 0.4)))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(width: max(1, proxy.size.width - 40), height: rowHeight)
                                    .accessibilityIdentifier(offset == 0 ? "shotguide.creator.reader.current"
                                        : "shotguide.creator.reader.line.\(offset)")
                            } else {
                                Color.clear.frame(height: rowHeight).accessibilityHidden(true)
                            }
                        }
                    }
                    .frame(width: proxy.size.width, height: readingHeight)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
                        guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
                        let distance = min(5, max(1, Int((abs(drag.translation.height) / max(28, rowHeight)).rounded())))
                        intervalStarted = nil
                        playback.move(by: drag.translation.height < 0 ? distance : -distance,
                                      count: passages.count, preservingPlayback: true)
                        scheduleRevision += 1
                        recordAction(drag.translation.height < 0 ? "swipe_next" : "swipe_previous")
                    })
                    .onTapGesture(count: 2) { if !isRecording { settleInterval(); playback.pause(); onEdit() } }
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    Text("\(playback.index + 1) / \(passages.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(textColor.opacity(0.7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 5)
                        .accessibilityIdentifier("shotguide.creator.reader.progress")
                        .allowsHitTesting(false)
                }
                controls(compact: compact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .task(id: key) {
                let preparationStarted = ProcessInfo.processInfo.systemUptime
                let cached = documentCache?.script == key.script ? documentCache : nil
                let prepared = await Task.detached(priority: .userInitiated) {
                    let cache = cached ?? DocumentCache(script: key.script, document: TeleprompterDocument(script: key.script))
                    let result = TeleprompterReadingPlan(document: cache.document, charactersPerLine: key.columns,
                        visibleLines: key.lines, lineHeight: key.fontSize * 1.25, pointsPerSecond: key.speed)
                    return (cache, result)
                }.value
                guard !Task.isCancelled else { return }
                let (cache, result) = prepared
                settleInterval()
                documentCache = cache
                // Respect pause/stop actions that happened while a long script was prepared.
                let wasPlaying = playback.isPlaying
                let previousIndex = playback.index
                let oldCount = plan?.passages.count ?? 0
                CameraDiagnostics.shared.record("creator_prompter_plan_ready", fields: [
                    "passage_count": String(result.passages.count),
                    "previous_index": String(previousIndex),
                    "columns": String(key.columns), "lines": "5", "document_reused": String(cached != nil),
                    "preparation_ms": String((ProcessInfo.processInfo.systemUptime - preparationStarted) * 1000)
                ])
                plan = result
                playback.restart(playing: false)
                if oldCount > 0 {
                    let index = Int(Double(previousIndex) / Double(oldCount) * Double(result.passages.count))
                    playback.move(by: index, count: result.passages.count)
                }
                if wasPlaying, !result.passages.isEmpty { playback.toggle() }
                scheduleRevision += 1
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.creator.reader")
        .accessibilityValue(playback.isFinished ? "Finished" : (playback.isPlaying ? "Playing" : "Paused"))
        .task(id: ScheduleKey(playback: playback, revision: scheduleRevision, active: scenePhase == .active)) {
            guard scenePhase == .active, let duration = playback.remainingDuration(in: plan?.passages ?? []) else { return }
            intervalStarted = ProcessInfo.processInfo.systemUptime
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            guard !Task.isCancelled else { return }
            schedulerMetrics.wakeups += 1
            settleInterval()
        }
        .onAppear { if isRecording { playback.restart(playing: true); scheduleRevision += 1 } }
        .onChange(of: isRecording) { _, recording in
            settleInterval()
            if recording { playback.restart(playing: true) }
            else { playback.pause() }
            scheduleRevision += 1
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { settleInterval(); playback.pause() }
        }
        .onDisappear { intervalStarted = nil; playback.pause() }
    }

    private func settleInterval() {
        guard let started = intervalStarted else { return }
        intervalStarted = nil
        playback.advance(by: ProcessInfo.processInfo.systemUptime - started, passages: plan?.passages ?? [])
    }

    private func recordAction(_ id: String) {
        CameraDiagnostics.shared.record("creator_prompter_action", fields: [
            "action": id, "passage_index": String(playback.index),
            "passage_count": String(plan?.passages.count ?? 0), "playing": String(playback.isPlaying),
            "scheduler_wakeups": String(schedulerMetrics.wakeups),
            "reader_elapsed_seconds": String(ProcessInfo.processInfo.systemUptime - schedulerMetrics.started)
        ])
    }

    @ViewBuilder
    private func controls(compact: Bool) -> some View {
        if compact {
            VStack(spacing: 0) {
                HStack(spacing: 0) { previousButton; playButton; nextButton }
                HStack(spacing: 0) { restartButton; editButton }
            }
        } else {
            HStack(spacing: 0) { restartButton; previousButton; playButton; nextButton; editButton }
        }
    }

    private func control(_ title: String, symbol: String, id: String, disabled: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button {
            action()
            scheduleRevision += 1
            recordAction(id)
        } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(textColor)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier("shotguide.creator.reader.\(id)")
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
    }

    private var previousButton: some View {
        control("Previous Sentence", symbol: "backward.end.fill", id: "previous", disabled: playback.index == 0) {
            intervalStarted = nil
            playback.move(by: -1, count: plan?.passages.count ?? 0)
        }
    }
    private var nextButton: some View {
        control("Next Sentence", symbol: "forward.end.fill", id: "next",
                disabled: playback.index + 1 >= (plan?.passages.count ?? 0)) {
            intervalStarted = nil
            playback.move(by: 1, count: plan?.passages.count ?? 0)
        }
    }
    private var playButton: some View {
        control(playback.isPlaying ? "Pause Prompter" : "Play Prompter",
                symbol: playback.isPlaying ? "pause.fill" : "play.fill", id: "play",
                disabled: plan?.passages.isEmpty != false) {
            let wasPlaying = playback.isPlaying
            settleInterval()
            if wasPlaying { playback.pause() } else { playback.toggle() }
        }
    }
    private var restartButton: some View {
        control("Restart Prompter", symbol: "arrow.counterclockwise", id: "restart") {
            intervalStarted = nil
            playback.restart(playing: false)
        }
    }
    private var editButton: some View {
        control("Edit Prompt", symbol: "pencil", id: "edit", disabled: isRecording) { settleInterval(); playback.pause(); onEdit() }
    }
}
