#if os(iOS)
import SwiftUI
import UIKit

/// Return hands focus to the next field without first dismissing the keyboard.
struct ComposeField: UIViewRepresentable {
    let title: String
    @Binding var text: String
    var deleteRecipient: (() -> Void)?
    let submit: () -> Void

    private var entry: String {
        get { deleteRecipient == nil ? text : String(RecipientLine(text).entry) }
        nonmutating set {
            text = deleteRecipient == nil ? newValue : RecipientLine(text).prefix + newValue
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Input {
        let field = Input()
        if deleteRecipient != nil {
            field.textContentType = .emailAddress
            field.keyboardType = .emailAddress
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        } else {
            field.placeholder = title
        }
        field.accessibilityLabel = title
        field.font = .preferredFont(forTextStyle: deleteRecipient == nil ? .headline : .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        field.returnKeyType = .next
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.edited), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Input, context: Context) {
        context.coordinator.parent = self
        field.deleteRecipient = deleteRecipient
        let value = entry
        if field.text != value { field.text = value }
    }

    final class Input: UITextField {
        var deleteRecipient: (() -> Void)?

        override func deleteBackward() {
            if !hasText, let deleteRecipient { deleteRecipient() }
            else { super.deleteBackward() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ComposeField
        init(_ parent: ComposeField) { self.parent = parent }

        @objc func edited(_ field: UITextField) {
            let value = field.text ?? ""
            parent.entry = value
            // A separator can turn the leading text into a pill. Finish that edit
            // before the next keystroke, even if SwiftUI hasn't redrawn yet.
            let entry = parent.entry
            if entry != value { field.text = entry }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.submit()
            return false
        }
    }
}
#endif
