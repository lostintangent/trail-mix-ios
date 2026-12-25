#if os(iOS)
import SwiftUI

/// Use the system's preferred bar edge, including changes as the display folds.
struct VerticalBarReader: UIViewRepresentable {
    @Binding var hasRail: Bool

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.hasRail = $hasRail
        view.setNeedsLayout()
    }

    final class Probe: UIView {
        var hasRail: Binding<Bool>?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard window != nil, let hasRail else { return }
            let preferred = traitCollection.verticalBarEdge != .unspecified
            guard hasRail.wrappedValue != preferred else { return }
            Task { @MainActor [weak self] in
                guard let self, window != nil else { return }
                hasRail.wrappedValue = traitCollection.verticalBarEdge != .unspecified
            }
        }
    }
}
#endif
