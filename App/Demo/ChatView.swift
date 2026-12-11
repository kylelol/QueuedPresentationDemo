import ComposableArchitecture
import SwiftUI

struct ChatView: View {
	@Bindable var store: StoreOf<ChatFeature>

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			ExampleAction("Queue native alert", "Disconnect Chat. Choose Retry in the alert to reconnect and increment the retry count.", icon: "exclamationmark.bubble") {
				store.send(.disconnected)
			}
			Divider()
			ExampleAction("Queue overlay alert", "Add three unread messages. Mark all as read on the custom card to clear the count.", icon: "bubble.left.and.bubble.right") {
				store.send(.messagesReceived(3))
			}
			VStack(spacing: 5) {
				LabeledContent("Chat", value: store.connected ? "Connected" : "Disconnected")
				LabeledContent("Retry actions received", value: "\(store.retries)")
				LabeledContent("Unread messages", value: "\(store.unreadCount)")
			}
			.font(.footnote.monospacedDigit())
		}
		.alert($store.scope(\.$alert, action: \.alert))
		.overlayAlert(item: $store.scope(\.$unreadPrompt, action: \.unreadPrompt)) { prompt, respond, dismiss in
			UnreadMessagesCard(
				unreadCount: prompt.count,
				markAllRead: { respond(.markAllRead) },
				later: dismiss
			)
		}
		.toast(item: $store.scope(\.$toast, action: \.toast)) { notice, _ in
			DefaultToastBadge(message: notice.message)
		}
	}
}
