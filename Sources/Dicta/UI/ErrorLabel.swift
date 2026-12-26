import SwiftUI

/// Only the icon is colored: warning colors are too pale for text in light mode.
struct ErrorLabel: View {
    let message: String

    init(_ message: String) { self.message = message }

    var body: some View {
        Label {
            Text(message)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}
