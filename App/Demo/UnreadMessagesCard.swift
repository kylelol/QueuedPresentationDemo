import SwiftUI

struct UnreadMessagesCard: View {
	let unreadCount: Int
	let markAllRead: @MainActor () -> Void
	let later: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Image(systemName: "bubble.left.and.bubble.right.fill")
				.font(.title2)
				.foregroundStyle(.teal)
				.padding(12)
				.background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
				.accessibilityHidden(true)
			Text("Catch up on chat")
				.font(.title2.bold())
				.accessibilityAddTraits(.isHeader)
			Text("^[\(unreadCount) unread message](inflect: true) in this room.")
				.foregroundStyle(.secondary)
			Button(action: markAllRead) {
				Label("Mark all as read", systemImage: "checkmark.circle")
					.frame(maxWidth: .infinity)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)
			Button("Later", action: later)
				.frame(maxWidth: .infinity, minHeight: 44)
		}
		.padding(24)
		.frame(maxWidth: 360, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
		.shadow(color: .black.opacity(0.18), radius: 18, y: 6)
	}
}
