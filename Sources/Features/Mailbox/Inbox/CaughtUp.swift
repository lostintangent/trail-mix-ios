#if os(iOS)
import SwiftUI

struct CaughtUp: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            Image("RestingFox", bundle: .module)
                .resizable().scaledToFit()
                .frame(width: 98)
                .shadow(color: .black.opacity(0.09), radius: 6, y: 4)
                .phaseAnimator(reduceMotion ? [false] : [false, true]) { fox, inhale in
                    fox.scaleEffect(x: 1, y: inhale ? 1.035 : 1, anchor: .bottom)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "zzz")
                                .font(.title3.bold())
                                .foregroundStyle(.secondary)
                                .offset(x: 14, y: inhale ? -20 : -15)
                                .opacity(inhale ? 0.95 : 0.55)
                        }
                } animation: { _ in .easeInOut(duration: 2.3) }
                .accessibilityHidden(true)
                .padding(.bottom, 10)
            Text("All caught up").font(.title2.bold())
            Text("No unread mail.").foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}
#endif
