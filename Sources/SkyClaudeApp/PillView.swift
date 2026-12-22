import SwiftUI
import SkyCore

@MainActor
final class PillModel: ObservableObject {
    enum Stage: Equatable { case hidden, running, finished(TaskStatus) }

    struct Entry: Identifiable, Equatable {
        enum Kind { case say, ok, error, note, user }
        let id = UUID()
        var kind: Kind
        var text: String
        var detail: String?
    }

    enum Prompt: Equatable {
        /// countdown nil = strict mode. `irreversible` false = a plain yes/no question (Yes / No instead of Allow / Cancel).
        case confirm(question: String, countdown: Double?, irreversible: Bool)
        case ask(question: String)
    }

    /// What the voice side of a prompt is doing.
    enum PromptVoice: Equatable {
        case off, speaking, listening, transcribing
        case heard(String)
        case hint(String)
    }
    static let levelCount = 30

    @Published var stage: Stage = .hidden
    @Published var phase: AgentPhase = .thinking
    @Published var mode: TaskMode = .doIt
    @Published var activity = ""
    @Published var turn = 0
    @Published var startedAt = Date()
    @Published var summary = ""
    @Published var caption: String?
    @Published var expanded = false
    @Published var transcript: [Entry] = []
    @Published var prompt: Prompt?
    @Published var promptStarted = Date()
    @Published var answer = ""
    @Published var stopFocused = false
    @Published var promptVoice: PromptVoice = .off
    @Published var promptLevels: [Float] = Array(repeating: 0, count: PillModel.levelCount)
    /// The prompt offers a microphone button (voice input is enabled and installed).
    @Published var promptMic = false
    /// Frames of the visible blocks in the panel's top-left coordinate space (for click-through of the empty area).
    var hitRects: [CGRect] = []
}

struct PillActions {
    var stop: () -> Void = {}
    var tapPill: () -> Void = {}
    var allow: () -> Void = {}
    var deny: () -> Void = {}
    var submitAnswer: () -> Void = {}
    var mic: () -> Void = {}
    var dragChanged: () -> Void = {}
    var dragEnded: () -> Void = {}
}

private struct HitRectsKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

private extension View {
    /// Material card with hairline border and soft shadow, in the given shape; reports its frame for hit-testing.
    func skyCard<S: InsettableShape>(_ shape: S) -> some View {
        self
            .background {
                ZStack {
                    shape.fill(Color.black.opacity(0.35))
                        .shadow(color: .black.opacity(0.28), radius: 12, x: 0, y: 5)
                    VisualEffect(material: .popover).clipShape(shape)
                    shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.38))
                    shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
            }
            .background(GeometryReader { g in
                Color.clear.preference(key: HitRectsKey.self, value: [g.frame(in: .named("pill"))])
            })
    }
}

// MARK: - Root

struct PillRootView: View {
    @ObservedObject var model: PillModel
    var actions: PillActions

    private let spring = Animation.spring(response: 0.34, dampingFraction: 0.86)

    var body: some View {
        VStack(spacing: 8) {
            if model.stage != .hidden {
                pill.transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
            if let prompt = model.prompt {
                PromptCard(model: model, prompt: prompt, actions: actions)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if model.expanded, model.stage != .hidden {
                TranscriptCard(entries: model.transcript)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let caption = model.caption, model.prompt == nil {
                Text(caption)
                    .font(.system(size: 15, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .frame(maxWidth: Theme.pillWidth)
                    .fixedSize(horizontal: true, vertical: false)
                    .skyCard(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .id(caption)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .coordinateSpace(name: "pill")
        .onPreferenceChange(HitRectsKey.self) { rects in
            MainActor.assumeIsolated { model.hitRects = rects }
        }
        .animation(spring, value: model.stage)
        .animation(spring, value: model.expanded)
        .animation(spring, value: model.prompt)
        .animation(.easeInOut(duration: 0.25), value: model.caption)
    }

    @ViewBuilder private var pill: some View {
        Group {
            if case .finished(let status) = model.stage {
                FinishedPill(status: status, summary: model.summary)
            } else {
                RunningPill(model: model, actions: actions)
            }
        }
        .frame(width: Theme.pillWidth)
        .frame(minHeight: Theme.pillHeight)
        .skyCard(RoundedRectangle(cornerRadius: Theme.pillHeight / 2, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.pillHeight / 2, style: .continuous))
        .onTapGesture { actions.tapPill() }
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { _ in actions.dragChanged() }
            .onEnded { _ in actions.dragEnded() })
    }
}

// MARK: - Pill contents

private struct RunningPill: View {
    @ObservedObject var model: PillModel
    var actions: PillActions

    var body: some View {
        HStack(spacing: 10) {
            PhaseGlyph(phase: model.phase)
                .frame(width: 22, height: 22)
            Text(model.activity)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .id(model.activity)
                .transition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.15), value: model.activity)
            TimelineView(.periodic(from: model.startedAt, by: 1)) { context in
                Text(meta(now: context.date))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            StopButton(focused: model.stopFocused, action: actions.stop)
        }
        .padding(.leading, 13)
        .padding(.trailing, 9)
    }

    private func meta(now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(model.startedAt)))
        let time = String(format: "%d:%02d", s / 60, s % 60)
        return model.turn > 0 ? "\(time) · \(Strings.turn) \(model.turn)" : time
    }
}

private struct FinishedPill: View {
    var status: TaskStatus
    var summary: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 13)
        .padding(.trailing, 16)
        .padding(.vertical, 7)
    }

    private var symbol: String {
        switch status {
        case .done: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .needsInput: return "questionmark.circle.fill"
        case .stopped, .running: return "stop.circle.fill"
        }
    }
    private var color: Color {
        switch status {
        case .done: return Theme.success
        case .failed: return Theme.failure
        case .needsInput: return Theme.caution
        case .stopped, .running: return .secondary
        }
    }
    private var title: String {
        switch status {
        case .done: return Strings.done
        case .failed: return Strings.failed
        case .needsInput: return Strings.needsInput
        case .stopped, .running: return Strings.stopped
        }
    }
}

/// Animated state mark at the left of the pill.
private struct PhaseGlyph: View {
    var phase: AgentPhase

    var body: some View {
        ZStack {
            switch phase {
            case .thinking, .idle, .finished:
                ThinkingRing()
            case .acting:
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
            case .waitingForUser:
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.pulse, options: .repeating)
            case .paused:
                Image(systemName: "pause.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: phase)
    }
}

private struct ThinkingRing: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().stroke(Theme.accent.opacity(0.18), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: 0.62)
                    .stroke(AngularGradient(colors: [Theme.accent.opacity(0), Theme.accent], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(223)),
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees((t.truncatingRemainder(dividingBy: 1.1) / 1.1) * 360))
            }
            .frame(width: 16, height: 16)
        }
    }
}

private struct StopButton: View {
    var focused: Bool
    var action: () -> Void
    // `@State` is a macro in this SDK and its plugin ships only with Xcode; the plain property wrapper type works everywhere.
    private let hoverState = State(initialValue: false)
    private var hover: Bool {
        get { hoverState.wrappedValue }
        nonmutating set { hoverState.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                if focused {
                    Text("\(Strings.stop) ↩").font(.system(size: 11.5, weight: .semibold))
                }
            }
            .foregroundStyle(hover || focused ? Color.white : Color.primary.opacity(0.75))
            .padding(.horizontal, focused ? 10 : 0)
            .frame(minWidth: 26, minHeight: 26)
            .background(Capsule().fill(hover || focused ? Theme.failure : Color.primary.opacity(0.10)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(Strings.stopHint)
        .accessibilityLabel(Strings.stop)
        .animation(.easeOut(duration: 0.15), value: focused)
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

// MARK: - Transcript

private struct TranscriptCard: View {
    var entries: [PillModel.Entry]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(entries) { entry in
                        row(entry).id(entry.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            .onChange(of: entries.count) { _, _ in
                guard let last = entries.last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .frame(width: Theme.pillWidth, height: 216)
        .skyCard(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }

    private func row(_ e: PillModel.Entry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol(e.kind))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color(e.kind))
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.text)
                    .font(.system(size: e.kind == .say ? 12.5 : 12, weight: e.kind == .say ? .medium : .regular))
                    .foregroundStyle(e.kind == .say || e.kind == .error || e.kind == .user ? Color.primary : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = e.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(e.kind == .error ? Theme.failure : Color.secondary.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func symbol(_ kind: PillModel.Entry.Kind) -> String {
        switch kind {
        case .say: return "quote.opening"
        case .ok: return "checkmark"
        case .error: return "xmark"
        case .note: return "info"
        case .user: return "person.fill"
        }
    }
    private func color(_ kind: PillModel.Entry.Kind) -> Color {
        switch kind {
        case .say: return Theme.accent
        case .ok: return Color.secondary.opacity(0.7)
        case .error: return Theme.failure
        case .note: return Theme.caution
        case .user: return Color.primary.opacity(0.7)
        }
    }
}

// MARK: - Confirm / ask

private struct PromptCard: View {
    @ObservedObject var model: PillModel
    var prompt: PillModel.Prompt
    var actions: PillActions
    @FocusState private var answerFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Image(systemName: isAsk ? "questionmark.bubble.fill" : irreversible ? "checkmark.shield.fill" : "questionmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(isAsk ? Strings.askTitle : irreversible ? Strings.confirmTitle : Strings.yesNoTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                hint
            }
            Text(question)
                .font(.system(size: 15, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isAsk {
                TextField(Strings.askPlaceholder, text: $model.answer)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .focused($answerFocused)
                    .onAppear { answerFocused = true }
            }

            voiceRow

            HStack(spacing: 8) {
                if model.promptMic { micButton }
                Spacer(minLength: 0)
                PromptButton(title: isAsk ? Strings.skip : irreversible ? Strings.cancel : Strings.no, key: "esc", prominent: false, action: actions.deny)
                PromptButton(title: isAsk ? Strings.send : irreversible ? Strings.allow : Strings.yes, key: "↩", prominent: true,
                             countdown: countdown.map { (model.promptStarted, $0) },
                             action: isAsk ? actions.submitAnswer : actions.allow)
            }
        }
        .padding(16)
        .frame(width: Theme.pillWidth)
        .skyCard(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }

    private var isAsk: Bool { if case .ask = prompt { return true }; return false }
    private var question: String {
        switch prompt {
        case .confirm(let q, _, _), .ask(let q): return q
        }
    }
    private var countdown: Double? { if case .confirm(_, let c, _) = prompt { return c }; return nil }
    private var irreversible: Bool { if case .confirm(_, _, let i) = prompt { return i }; return false }

    /// What the voice side is doing: reading the question, listening, transcribing, or what it understood.
    @ViewBuilder private var voiceRow: some View {
        Group {
            switch model.promptVoice {
            case .off:
                EmptyView()
            case .speaking:
                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                    Text(Strings.readingAloud).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            case .listening:
                HStack(spacing: 12) {
                    Waveform(levels: model.promptLevels)
                    Text(Strings.listening).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            case .transcribing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(Strings.transcribing).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            case .heard(let text):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "quote.opening").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
                    Text(text).font(.system(size: 14, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            case .hint(let text):
                Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: model.promptVoice == .off ? 0 : 32, alignment: .leading)
        .animation(.easeOut(duration: 0.15), value: model.promptVoice)
    }

    private var micButton: some View {
        let listening = model.promptVoice == .listening
        return Button(action: actions.mic) {
            Image(systemName: listening ? "mic.fill" : "mic")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(listening ? Color.white : Color.primary.opacity(0.7))
                .frame(width: 30, height: 30)
                .background(Circle().fill(listening ? Theme.accent : Color.primary.opacity(0.09)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(model.promptVoice == .transcribing)
        .help(listening ? Strings.voiceStop : Strings.voiceAnswer)
        .accessibilityLabel(listening ? Strings.voiceStop : Strings.voiceAnswer)
    }

    @ViewBuilder private var hint: some View {
        if let total = countdown {
            TimelineView(.periodic(from: model.promptStarted, by: 0.25)) { context in
                let left = max(0, Int((total - context.date.timeIntervalSince(model.promptStarted)).rounded(.up)))
                HStack(spacing: 8) {
                    Text(Strings.proceedsIn(left)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    KeyCap("⇥", label: Strings.tabToProceed)
                }
            }
        } else if !isAsk {
            Text(Strings.cancelsAutomatically).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct PromptButton: View {
    var title: String
    var key: String
    var prominent: Bool
    var countdown: (start: Date, total: Double)? = nil
    var action: () -> Void
    // `@State` is a macro in this SDK and its plugin ships only with Xcode; the plain property wrapper type works everywhere.
    private let hoverState = State(initialValue: false)
    private var hover: Bool {
        get { hoverState.wrappedValue }
        nonmutating set { hoverState.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let countdown {
                    TimelineView(.animation) { context in
                        let progress = min(1, max(0, context.date.timeIntervalSince(countdown.start) / countdown.total))
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.3), lineWidth: 2)
                            Circle().trim(from: 0, to: 1 - progress)
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 13, height: 13)
                    }
                }
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(key).font(.system(size: 10.5, weight: .medium, design: .rounded)).opacity(0.7)
            }
            .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.8))
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(Capsule().fill(prominent ? Theme.accent : Color.primary.opacity(hover ? 0.16 : 0.09)))
            .brightness(prominent && hover ? 0.06 : 0)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hover = $0 }
    }
}
