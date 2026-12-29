#if os(iOS)
import Mailroom
import SwiftUI

struct UndoButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, systemImage: "arrow.uturn.backward", action: action)
            .labelStyle(.titleAndIcon)
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(.bottom, 8)
            .transition(.scale(scale: 0.01, anchor: .bottom))
    }
}

struct UndoSendButton: View {
    let draft: Draft
    let press: SendPress
    let mailbox: Mailbox
    let reopen: () -> Void
    @State private var visible = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if visible {
                UndoButton("Undo Send") {
                    guard Date.now < press.buttonUntil else { return }
                    do {
                        if mailbox.checkingSend.removeValue(forKey: draft.id) != nil {
                            reopen()
                        } else if draft.precedingSave != nil {
                            try draft.undoBeforeSend()
                            reopen()
                        } else {
                            try draft.record(.undo(press), reference: draft.reference)
                        }
                    } catch { mailbox.failure = "Couldn’t save the Undo request. Try again." }
                }
                .accessibilityHint("Return this message to the composer")
                .accessibilityIdentifier("undoSend")
            }
        }
        .task(id: press.id) {
            let remaining = press.buttonUntil.timeIntervalSinceNow
            guard remaining > 0 else { visible = false; return }
            withAnimation(.snappy) { visible = true }
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            withAnimation(.snappy) { visible = false }
        }
        .onChange(of: phase) {
            if phase == .active && Date.now >= press.buttonUntil { visible = false }
        }
    }
}
#endif
