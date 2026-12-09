import ComposableArchitecture
import SwiftUI

struct StreamScreen: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 24) {
					Button("Schedule sheet in 5 seconds", systemImage: "clock") {
						store.send(.demo(.delayedAttention))
					}
					.buttonStyle(.bordered)
					UnmountedChildDemo(store: store)
					EditorExamplesView(store: store)
					PlayerView(store: store.scope(state: \.player, action: \.player)) { close in
						PlayerDetailsView(store: store, dismiss: close)
					}
					ChannelView(
						store: store.scope(state: \.room.conversation.channel, action: \.room.conversation.channel),
						showBoth: { store.send(.demo(.bothToasts)) },
						alertThenSheet: { store.send(.demo(.alertThenSheet)) }
					)
					Button("Run toasts → sheet demo", systemImage: "play.circle") {
						store.send(.demo(.toastsThenSheet))
					}
					.buttonStyle(.bordered)
					QueueReadout(store: store.scope(state: \.queue, action: \.queue))
				}
				.padding(.horizontal, 20)
				.padding(.bottom, 24)
			}
			.navigationTitle(store.title)
			.background(Color(.systemGroupedBackground))
		}
	}
}

extension StreamScreen {
	struct ChannelView: View {
		let store: StoreOf<ChannelFeature>
		let showBoth: () -> Void
		let alertThenSheet: () -> Void

		var body: some View {
			VStack(alignment: .leading, spacing: 8) {
				ChatView(store: store.scope(state: \.chat, action: \.chat), runAlertThenSheet: alertThenSheet)
				Button("Queue three toasts", systemImage: "list.number") {
					store.send(.queueThreeToasts)
				}
				.buttonStyle(.borderedProminent)
				Button("Show both toasts", systemImage: "rectangle.split.1x2") { showBoth() }
					.buttonStyle(.borderedProminent)
				Button("Show channel toast", systemImage: "pin") { store.send(.messagePinned) }
					.buttonStyle(.bordered)
			}
			.queuedToast(item: store.toast) { notice, _ in
				DefaultToastBadge(message: notice.message)
			}
			.queuedToasts(items: store.activities) { notice, dismiss in
				ActivityToast(message: notice.message, dismiss: dismiss)
			}
		}
	}
}

extension StreamScreen {
	struct ActivityToast: View {
		let message: String
		let dismiss: () -> Void

		var body: some View {
			HStack(spacing: 12) {
				Image(systemName: "checkmark.circle.fill")
					.font(.title2)
					.foregroundStyle(.mint)
					.accessibilityHidden(true)
				Text(message).font(.headline)
				Button(action: dismiss) {
					Image(systemName: "xmark")
						.font(.subheadline.bold())
						.frame(width: 44, height: 44)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Dismiss " + message)
			}
			.padding(.horizontal, 18)
			.padding(.vertical, 2)
			.foregroundStyle(.white)
			.background(Color(red: 0.08, green: 0.20, blue: 0.23), in: RoundedRectangle(cornerRadius: 14))
		}
	}
}
