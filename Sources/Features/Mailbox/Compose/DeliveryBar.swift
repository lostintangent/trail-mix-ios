#if os(iOS)
import Mailroom
import SwiftUI

/// Keep a handoff alive while iOS backgrounds the app. Its request is already on disk.
@MainActor
final class BackgroundTime {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Mail handoff") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

struct DeliveryBar: View {
    let draft: Draft
    let mailbox: Mailbox
    let reopen: (Draft) -> Void
    @State private var delivery = Delivery()
    @State private var retry = 0
    @State private var showingFailure = false
    @Environment(\.scenePhase) private var phase

    private struct Run: Equatable {
        let operation: Data?
        let retry: Int
    }

    var body: some View {
        let work = try? draft.operation()
        let waiting = delivery.status == .waiting
        ZStack {
            if case .discard = work, delivery.status == .working {
                Color.clear.frame(width: 0, height: 0)
            } else {
                bar(work, waiting: waiting)
            }
        }
        .onChange(of: mailbox.outboxRevision) {
            if case .watch = work { retry += 1 }
            else if waiting { retry += 1 }
        }
        .onChange(of: phase) {
            if phase == .active && waiting { retry += 1 }
        }
        .task(id: Run(operation: draft.handoff, retry: retry)) {
            let background: BackgroundTime?
            if case .watch = work { background = nil } else { background = BackgroundTime() }
            defer { background?.end() }
            await delivery.follow(draft, in: mailbox, reopen: reopen)
        }
    }

    private func bar(_ work: Handoff?, waiting: Bool) -> some View {
        HStack(spacing: 12) {
            if work?.press != nil {
                AirmailStripe().frame(width: 6, height: 40)
            }
            if delivery.status == .unconfirmed {
                Text("Couldn’t verify the request.")
                Spacer()
                Button("Check Again") { retry += 1 }
            } else if let press = work?.press {
                if case .failed(let reason) = delivery.status {
                    Text("Send Failed").font(.headline)
                    Spacer()
                    Button("Review") { showingFailure = true }
                        .alert("Send Failed", isPresented: $showingFailure) {
                            Button("Return to Draft") { undo(press) }
                            Button("Close", role: .cancel) {}
                        } message: { Text(reason) }
                } else if case .undo = work {
                    ProgressView()
                    Text(waiting ? "Waiting to undo…" : "Undoing Send…")
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let seconds = Int(ceil(press.undoUntil.timeIntervalSince(tick.date)))
                        HStack {
                            Text(waiting ? "Reconnecting…" : "Sending…").font(.headline)
                            Spacer()
                            if seconds > 0 {
                                Text(seconds, format: .number)
                                    .monospacedDigit().foregroundStyle(.secondary)
                                Button("Undo Send") { undo(press) }
                                    .accessibilityIdentifier("undoSend")
                            } else {
                                ProgressView()
                            }
                        }
                    }
                }
            } else if case .discard = work {
                ProgressView()
                Text("Waiting to delete draft…")
            } else {
                ProgressView()
                Text(waiting ? "Waiting to save…" : "Saving Draft…")
            }
        }
        .buttonStyle(.glass)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 500)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func undo(_ press: SendPress) {
        do { try draft.record(.undo(press), reference: draft.reference) }
        catch { mailbox.failure = "Couldn’t save the Undo request. Try again." }
    }
}

private struct AirmailStripe: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let elapsed = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                let progress = reduceMotion ? 0 : elapsed * 24
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                for index in -3...4 {
                    let y = Double(index) * 12 + progress
                    var stripe = Path()
                    stripe.move(to: CGPoint(x: 0, y: y))
                    stripe.addLine(to: CGPoint(x: size.width, y: y - 4))
                    stripe.addLine(to: CGPoint(x: size.width, y: y + 3))
                    stripe.addLine(to: CGPoint(x: 0, y: y + 7))
                    stripe.closeSubpath()
                    context.fill(stripe, with: .color(index.isMultiple(of: 2) ? .red : .blue))
                }
            }
        }
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}
#endif
