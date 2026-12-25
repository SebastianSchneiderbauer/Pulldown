import AppKit
import PulldownCore
import SwiftUI

/// The five bars of the logo as the job symbol. They fill one after another, then hop once.
struct FiveBars: View {
    /// Nil shows the plain symbol.
    var progress: Double?
    var finished = false
    var size: CGFloat = 18
    @Environment(\.theme) private var theme

    /// Three narrow bars are the stem, two wider ones the head.
    static let widths: [CGFloat] = [0.34, 0.34, 0.34, 1, 0.5]

    var body: some View {
        VStack(spacing: size * 0.075) {
            ForEach(0..<5, id: \.self) { i in
                let fill = progress.map { ($0 * 5 - Double(i)).clamped(0, 1) } ?? 1
                ZStack {
                    Capsule().fill(theme.colors.controlFillPressed)
                    Capsule().fill(i > 2 ? theme.colors.accent : theme.colors.textSecondary).opacity(fill)
                }
                .frame(width: size * Self.widths[i], height: size * 0.14)
            }
        }
        .frame(width: size, height: size)
        .animation(Motion.base, value: progress.map { Int($0 * 20) })
        .modifier(Hop(trigger: finished))
        .accessibilityHidden(true)
    }
}

/// A full-width fill, clipped by its track and moved by offset, never an animated width.
struct ProgressTrack: View {
    let fraction: Double
    @Environment(\.theme) private var theme
    var body: some View {
        GeometryReader { geo in
            Rectangle().fill(theme.colors.accent.opacity(0.32))
                .offset(x: (fraction.clamped(0, 1) - 1) * geo.size.width)
                .animation(Motion.base, value: fraction)
        }
        .background(theme.colors.controlFill)
    }
}

/// Run, then the progress in the same place, then Show in Finder.
struct RunButton: View {
    let title: String
    let job: Job?
    var fixable = false
    var primary = true
    let run: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var showsLog = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
        VStack(alignment: .leading, spacing: theme.spacing.s) {
            ZStack {
                switch job?.state {
                case .waiting, .running:
                    if let job {
                        HStack(spacing: theme.spacing.s) {
                            Text(job.state == .waiting ? "Waiting" : "\(Int(job.progress * 100)) %").monospacedDigit().contentTransition(.numericText())
                            Text(job.remaining.map(Format.remaining) ?? "").foregroundStyle(theme.colors.textSecondary)
                            Spacer(minLength: 0)
                            Button { app.queue.cancel(job) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                                .buttonStyle(PressScaleStyle()).foregroundStyle(theme.colors.textSecondary)
                                .help("Stop. The unfinished file is removed.").accessibilityLabel("Stop")
                        }
                        .font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                        .padding(.leading, theme.spacing.m).padding(.trailing, 3)
                        .frame(height: 30)
                        .background(ProgressTrack(fraction: job.progress))
                        .clipShape(shape)
                        .transition(Motion.presence())
                    }
                case .finished:
                    Button { if let job { app.showInFinder(job) } } label: { Text("Show in Finder").frame(maxWidth: .infinity) }
                        .buttonStyle(PButtonStyle(kind: .secondary, fullWidth: true))
                        .transition(Motion.presence())
                default:
                    Button(action: run) { Text(job == nil ? title : "Run again").frame(maxWidth: .infinity) }
                        .buttonStyle(PButtonStyle(kind: primary && !(fixable && job != nil) ? .primary : .secondary, fullWidth: true))
                        .transition(Motion.presence())
                }
            }
            .frame(height: 30)
            if case let .failed(reason) = job?.state, let job {
                VStack(alignment: .leading, spacing: theme.spacing.xs) {
                    Text(reason).font(theme.font(.caption)).foregroundStyle(theme.colors.danger).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: theme.spacing.xs) {
                        if fixable { Button("Fix with Claude") { app.chat.fix(job) }.buttonStyle(PButtonStyle(kind: .secondary, compact: true)) }
                        Button("Show log") { showsLog = true }.buttonStyle(PButtonStyle(kind: .quiet, compact: true))
                            .popover(isPresented: $showsLog) { LogView(text: job.log) }
                    }
                }
                .transition(Motion.presence(from: .top))
            }
        }
        .animation(Motion.base, value: job?.state)
        .shake(failures)
    }

    private var failures: Int { if case .failed = job?.state { 1 } else { 0 } }
}

struct LogView: View {
    let text: String
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ScrollView { Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            Button("Copy log") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
        }
        .padding(12).frame(width: 520, height: 300)
    }
}

/// The left panel: what was run, newest first.
struct QueuePanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.s) {
            HStack {
                SectionTitle("Queue")
                if app.queue.jobs.contains(where: { !$0.isActive }) {
                    Button("Clear") { animate(.base) { app.queue.clearFinished() } }.buttonStyle(PButtonStyle(kind: .quiet, compact: true))
                        .help("Removes finished jobs from this list only. Files stay.")
                        .transition(.opacity)
                }
            }
            .frame(height: 28)
            if app.queue.jobs.isEmpty {
                Text("Edits you run show up here.").font(theme.font(.body)).foregroundStyle(theme.colors.textSecondary)
            }
            ScrollView {
                LazyVStack(spacing: theme.spacing.xs) {
                    ForEach(app.queue.jobs.reversed()) { job in JobRow(job: job).transition(Motion.presence(from: .top)) }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(theme.spacing.m)
        .padding(.top, theme.layout.topBar - theme.spacing.s)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.colors.window)
        .overlay(alignment: .trailing) { theme.colors.hairline.frame(width: 1) }
        .animation(Motion.base, value: app.queue.jobs.map(\.id))
    }
}

private struct JobRow: View {
    let job: Job
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var hover = false

    var body: some View {
        HStack(spacing: theme.spacing.s) {
            FiveBars(progress: job.state == .finished ? 1 : job.progress, finished: job.state == .finished)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.output?.lastPathComponent ?? job.plan.input.name).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary).lineLimit(1).truncationMode(.middle)
                Text(detail).font(theme.font(.caption)).foregroundStyle(failed ? theme.colors.danger : theme.colors.textSecondary)
                    .lineLimit(failed ? 3 : 1).monospacedDigit().contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            if job.isActive {
                IconButton(symbol: "xmark", help: "Stop this job") { app.queue.cancel(job) }.transition(.opacity)
            } else if job.state == .finished, hover {
                IconButton(symbol: "magnifyingglass", help: "Show in Finder") { app.showInFinder(job) }.transition(.opacity)
            }
        }
        .padding(.horizontal, theme.spacing.s).padding(.vertical, 6).frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(hover ? theme.colors.controlFillHover : theme.colors.controlFill))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.snap, value: hover)
        .animation(Motion.base, value: job.state)
        .shake(failed ? 1 : 0)
        .modifier(DragResult(job: job))
        .contextMenu {
            if job.state == .finished {
                Button("Show in Finder") { app.showInFinder(job) }
                Button("Open the result") { if let u = job.output { app.open([u]) } }
                Button("Save as preset…") { app.offerSaving(job.plan.plan, name: job.title) }
            }
            if case .failed = job.state { Button("Fix with Claude") { app.chat.fix(job) } }
            Button(job.isActive ? "Stop" : "Remove from the list") { if job.isActive { app.queue.cancel(job) } else { app.queue.remove(job) } }
        }
    }

    private var failed: Bool { if case .failed = job.state { true } else { false } }
    private var detail: String {
        switch job.state {
        case .waiting: "\(job.title) · waiting"
        case .running: "\(Int(job.progress * 100)) %" + (job.remaining.map { " · " + Format.remaining($0) } ?? "")
        case .finished: job.title + (job.outputSize.map { " · " + Format.bytes($0) } ?? "")
        case let .failed(reason): reason
        case .cancelled: "Stopped"
        }
    }
}

/// Finished results can be dragged out of the window.
struct DragResult: ViewModifier {
    let job: Job?
    func body(content: Content) -> some View {
        if let url = job?.output { content.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }.help("Drag the result anywhere") } else { content }
    }
}
