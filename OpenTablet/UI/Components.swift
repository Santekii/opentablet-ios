import SwiftUI

/// Строка «метка — значение» (аналог LabeledContent, но для iOS 15).
struct InfoRow: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .font(.callout.monospaced())
                .foregroundColor(.secondary)
        }
    }
}
