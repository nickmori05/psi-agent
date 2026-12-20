import SwiftUI

/// Normal chat application layer. The Pilot bot UI lives in ../Pilot.
/// This is intentionally a shell for the standard chat experience.
struct ChatAppView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Chat")
                .font(.system(size: 22, weight: .semibold))
            Text("Normal chat interface goes here.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}
