import ComposableArchitecture
import SwiftUI

struct ChatView: View {
	let store: StoreOf<ChatFeature>
	let runAlertThenSheet: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("Chat").font(.title2.bold())
				Spacer()
				Label(store.connected ? "Connected" : "Disconnected",
					  systemImage: store.connected ? "checkmark.circle.fill" : "bolt.slash.fill")
					.font(.subheadline)
					.foregroundStyle(store.connected ? Color.green : Color.orange)
			}
			Text("Retry actions received: \(store.retries)")
				.font(.subheadline.monospacedDigit())
			LabeledContent("Unread messages", value: "\(store.unreadCount)")
				.monospacedDigit()
			Button("Receive 3 messages", systemImage: "bubble.left.and.bubble.right") {
				store.send(.messagesReceived(3))
			}
			.buttonStyle(.borderedProminent)
			Button("Run alert → sheet", systemImage: "arrow.right.square") {
				runAlertThenSheet()
			}
			.buttonStyle(.bordered)
		}
		.queuedAlert(store.alert, response: StreamAlertResponse.chat)
		.queuedOverlayAlert(item: store.unreadPrompt, response: StreamAlertResponse.unreadPrompt) { prompt, respond, dismiss in
			UnreadMessagesCard(
				unreadCount: prompt.count,
				markAllRead: { respond(.markAllRead) },
				later: dismiss
			)
		}
		.queuedToast(item: store.toast) { notice, _ in
			DefaultToastBadge(message: notice.message)
		}
	}
}
