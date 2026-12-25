import PulldownCore
import SwiftUI

struct ChatPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var cards
    @ViewState private var arrived = false
    @ViewState private var atBottom = true
    @ViewState private var reallyAtBottom = true
    @ViewState private var drop: CGPoint?
    @ViewState private var position = ScrollPosition(edge: .bottom)

    var body: some View {
        let chat = app.chat
        VStack(spacing: 0) {
            ZStack {
                if chat.messages.isEmpty { empty.transition(Motion.presence()) } else { conversation.transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            WaitingList()
            Composer().padding(theme.spacing.m)
        }
        .padding(.top, theme.layout.topBar)
        // The content follows the panel a beat later.
        .opacity(arrived ? 1 : 0).offset(x: arrived || Motion.reduce ? 0 : 18)
        .background(theme.colors.window)
        .overlay(alignment: .leading) { theme.colors.hairline.frame(width: 1) }
        .overlay { if drop != nil { RoundedRectangle(cornerRadius: theme.radii.card).strokeBorder(theme.colors.accent, lineWidth: 2).padding(6).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], delegate: FileDrop(app: app, location: $drop, adding: true))
        .onAppear { withAnimation(Motion.spatial.delay(Motion.reduce ? 0 : 0.06)) { arrived = true } }
    }

    private var empty: some View {
        let chat = app.chat
        return VStack(alignment: .leading, spacing: theme.spacing.m) {
            if let problem = chat.problem {
                FailureView(failure: problem)
            } else {
                Text(app.current == nil ? "Open a file, then say what should happen to it." : "Say what should happen to the video, and you’ll see the edit before it runs.")
                    .font(theme.font(.body)).foregroundStyle(theme.colors.textSecondary)
                ForEach(chat.suggestions, id: \.self) { s in
                    Button { chat.submit(s) } label: { Text(s).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(PButtonStyle(kind: .secondary, fullWidth: true))
                }
            }
        }
        .padding(theme.spacing.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacing.l) {
                ForEach(app.chat.messages) { m in
                    MessageView(message: m, cards: cards)
                        .transition(m.role == .person ? Motion.presence(from: .bottom, anchor: .bottomTrailing, distance: 60) : Motion.presence(from: .bottom, anchor: .bottomLeading, distance: 20))
                }
            }
            .padding(theme.spacing.l)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.never)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 40 } action: { _, now in
            reallyAtBottom = now
            if now { atBottom = true; return }
            // The view may just be on its way to a new message, so the button waits a moment.
            Task { try? await Task.sleep(for: .milliseconds(400)); if !reallyAtBottom { atBottom = false } }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { old, new in
            // New lines only pull the view along if it was at the end before.
            if new > old, atBottom || app.chat.messages.last?.shown.isEmpty == true { animate(.base) { position.scrollTo(edge: .bottom) } }
        }
        .overlay(alignment: .bottom) {
            if !atBottom {
                Button { animate(.base) { position.scrollTo(edge: .bottom) } } label: { Label("Jump to latest", systemImage: "arrow.down").font(theme.font(.label)).padding(.horizontal, 12).frame(height: 28).surface(theme, radius: 14) }
                    .buttonStyle(PressScaleStyle()).padding(.bottom, theme.spacing.s).transition(Motion.presence(from: .bottom))
            }
        }
        .animation(Motion.base, value: atBottom)
    }
}

private struct MessageView: View {
    let message: ChatMessage
    let cards: Namespace.ID
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var hover = false

    var body: some View {
        if message.role == .person {
            Text(message.text).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary).textSelection(.enabled)
                .padding(.horizontal, theme.spacing.m).padding(.vertical, theme.spacing.s)
                .background(RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous).fill(theme.colors.controlFillHover))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 40)
                .help(message.file ?? "")
        } else {
            VStack(alignment: .leading, spacing: theme.spacing.s) {
                if let card = message.card {
                    PlanCardView(card: card).matchedGeometryEffect(id: card.id, in: cards, properties: Motion.reduce ? [] : .position)
                        .transition(Motion.reduce ? .opacity : .scale(scale: 0.4, anchor: .topLeading).combined(with: .opacity))
                }
                if let status = message.status {
                    Text(status).font(theme.font(.body)).foregroundStyle(theme.colors.textSecondary).modifier(Breathe(active: true)).contentTransition(.opacity)
                        .transition(Motion.presence(anchor: .leading))
                }
                if !message.shown.isEmpty {
                    Text(message.shown).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary).textSelection(.enabled).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let failure = message.failure { FailureView(failure: failure).transition(Motion.presence(from: .top)) }
                if !message.answers.isEmpty {
                    FlowRow(spacing: theme.spacing.xs) {
                        ForEach(message.answers, id: \.self) { a in
                            Button { app.chat.submit(a) } label: { Text(a).font(theme.font(.label)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.colors.controlFillHover)) }
                                .buttonStyle(PressScaleStyle()).foregroundStyle(theme.colors.textPrimary)
                        }
                    }
                    .transition(Motion.presence(from: .top, anchor: .topLeading))
                }
                Text(message.footer ?? "").font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary).opacity(hover && !message.isLive ? 1 : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .onHover { hover = $0 }.animation(Motion.snap, value: hover)
        }
    }
}

/// Every way the chat can be unavailable, in one sentence with one way on.
struct FailureView: View {
    let failure: ClaudeFailure
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.s) {
            Text(text).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: theme.spacing.xs) {
                switch failure {
                case .notInstalled:
                    Button("Open the install page") { NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs/en/setup")!) }.buttonStyle(PButtonStyle(compact: true))
                    retry
                case .signedOut:
                    Button("Sign in to Claude Code") { app.chat.signIn() }.buttonStyle(PButtonStyle(compact: true))
                    retry
                case .limit: Button("Use a preset") { app.toggleChat() }.buttonStyle(PButtonStyle(compact: true))
                case .modelUnavailable: Button("Choose another model") { app.chat.togglePicker() }.buttonStyle(PButtonStyle(compact: true))
                case .offline, .other: EmptyView()
                }
            }
        }
    }

    private var retry: some View { Button("Check again") { Task { await app.chat.check() } }.buttonStyle(PButtonStyle(kind: .quiet, compact: true)) }

    private var text: String {
        switch failure {
        case .notInstalled: "The chat needs Claude Code, which isn’t installed on this Mac. Presets work without it."
        case .signedOut: "Claude Code isn’t signed in. Presets work without it."
        case let .limit(resets): "Your Claude plan’s limit is reached" + (resets.map { ". It resets \($0.formatted(.relative(presentation: .named))) at \($0.formatted(date: .omitted, time: .shortened))" } ?? "") + ". Presets keep working."
        case .offline: "Claude can’t be reached. Check the internet connection and try again."
        case .modelUnavailable: "This model isn’t part of your Claude plan."
        case let .other(reason): reason
        }
    }
}

private struct WaitingList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(spacing: theme.spacing.xs) {
            ForEach(app.chat.waiting) { w in
                HStack(spacing: 0) {
                    Text(w.text).font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                    Spacer(minLength: theme.spacing.s)
                    IconButton(symbol: "pencil", help: "Edit this message") { app.chat.editWaiting(w) }
                    IconButton(symbol: "xmark", help: "Remove this message") { app.chat.removeWaiting(w) }
                }
                .padding(.leading, theme.spacing.m)
                .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(theme.colors.controlFill))
                .transition(Motion.presence(from: .bottom))
            }
        }
        .padding(.horizontal, theme.spacing.m)
    }
}
