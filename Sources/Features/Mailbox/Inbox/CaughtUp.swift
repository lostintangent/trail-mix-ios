#if os(iOS)
import SwiftUI

struct CaughtUp: View {
    enum Kind { case unread, junk, flagged }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            Image("MailFox", bundle: .module)
                .resizable().scaledToFit()
                .frame(width: 98)
                .overlay { eyes }
                .shadow(color: .black.opacity(0.09), radius: 6, y: 4)
                .phaseAnimator(reduceMotion ? [false] : [false, true]) { fox, inhale in
                    fox.scaleEffect(x: 1, y: inhale ? 1.035 : 1, anchor: .bottom)
                        .overlay(alignment: .topTrailing) {
                            accent(inhale: inhale)
                                .offset(x: 14, y: inhale ? -20 : -15)
                        }
                } animation: { _ in .easeInOut(duration: 2.3) }
                .accessibilityHidden(true)
                .padding(.bottom, 10)
            switch kind {
            case .unread:
                Text("All caught up").font(.title2.bold())
                Text("No unread mail.").foregroundStyle(.secondary)
            case .junk:
                Text("All clear").font(.title2.bold())
                Text("No junk mail.").foregroundStyle(.secondary)
            case .flagged:
                Text("Nothing flagged").font(.title2.bold())
                Text("Mail you flag appears here.").foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    @ViewBuilder
    private func accent(inhale: Bool) -> some View {
        switch kind {
        case .unread:
            Image(systemName: "zzz")
                .font(.title3.bold())
                .foregroundStyle(.secondary)
                .opacity(inhale ? 0.95 : 0.55)
        case .junk:
            Image(systemName: "sparkles")
                .font(.title.bold())
                .foregroundStyle(.yellow)
                .scaleEffect(inhale ? 1.06 : 0.88)
        case .flagged:
            Image(systemName: "flag.fill")
                .font(.title2)
                .foregroundStyle(.yellow)
                .rotationEffect(.degrees(inhale ? 16 : 9), anchor: .bottomLeading)
        }
    }

    // Draw each expression in the fox artwork’s coordinate space.
    private var eyes: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 760, y: size.height / 720)
            let ink = GraphicsContext.Shading.color(Color(red: 0.22, green: 0.11, blue: 0.16))
            for x: CGFloat in [247, 513] {
                if kind == .flagged {
                    context.fill(Path(ellipseIn: CGRect(x: x - 32, y: 260, width: 78, height: 100)), with: ink)
                    context.fill(Path(ellipseIn: CGRect(x: x + 8, y: 274, width: 23, height: 23)), with: .color(.white))
                } else {
                    let y: CGFloat = kind == .junk ? 331 : 301
                    var eye = Path()
                    eye.move(to: CGPoint(x: x - 45, y: y))
                    eye.addQuadCurve(to: CGPoint(x: x + 45, y: y),
                                     control: CGPoint(x: x, y: kind == .junk ? 272 : 347))
                    context.stroke(eye, with: ink, style: StrokeStyle(lineWidth: 24, lineCap: .round))
                }
            }
        }
    }
}
#endif
