import ComposableArchitecture
import SwiftUI

struct StreamScreen: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		NavigationStack {
			ScrollView {
				// All example owners stay mounted while scrolling, except the explicit mount demo.
				VStack(alignment: .leading, spacing: 18) {
					RoomHeaderView(title: store.title, store: store.scope(state: \.header, action: \.header))
					ChannelView(store: store.scope(state: \.room.conversation.channel, action: \.room.conversation.channel))
					QueueReadout(store: store.scope(state: \.queue, action: \.queue))
					ExampleSection("Guided examples") {
						ExampleAction("Queue three bottom toasts", "Watch Draft saved, Attachment uploaded, and Message sent appear in order.", icon: "list.number") {
							store.send(.channel(.queueThreeToasts))
						}
						Divider()
						ExampleAction("Show both edges", "Chat requests a top toast and Channel requests a bottom toast. Both can appear together.", icon: "arrow.up.and.down") {
							store.send(.demo(.bothToasts))
						}
						Divider()
						ExampleAction("Interrupt toasts with a sheet", "Two toasts appear first. After 1.5 seconds, an urgent player sheet interrupts them.", icon: "rectangle.bottomhalf.inset.filled") {
							store.send(.demo(.toastsThenSheet))
						}
						Divider()
						ExampleAction("Queue an alert, then a sheet", "Dismiss the reconnect alert to give the player sheet its turn.", icon: "square.stack") {
							store.send(.demo(.alertThenSheet))
						}
					}
					ExampleSection("Sheets and alerts") {
						PlayerView(store: store.scope(state: \.player, action: \.player)) { close in
							PlayerDetailsView(store: store, dismiss: close)
						}
						Divider()
						ChatView(store: store.scope(state: \.room.conversation.channel.chat, action: \.room.conversation.channel.chat))
					}
					ExampleSection("Background events") {
						ExampleAction("Schedule a chat sync", "In six seconds, Chat requests a top toast. You can keep using the room while it waits.", icon: "arrow.triangle.2.circlepath") {
							store.send(.chat(.listenForSync))
						}
						Divider()
						ExampleAction("Schedule sheet in 5 seconds", "Switch rooms before the timer fires. Return here to see that the offscreen request was discarded.", icon: "clock") {
							store.send(.demo(.delayedAttention))
						}
					}
					ExampleSection("Editor sheets") { EditorExamplesView(store: store) }
					ExampleSection("Wait for a child view") { UnmountedChildDemo(store: store) }
				}
				.padding(16)
				.frame(maxWidth: 650)
				.frame(maxWidth: .infinity)
			}
			.navigationTitle("Presentation examples")
			.navigationBarTitleDisplayMode(.inline)
			.background(Color(.systemGroupedBackground))
		}
	}
}

struct ExampleSection<Content: View>: View {
	let title: String
	let content: Content

	init(_ title: String, @ViewBuilder content: () -> Content) {
		self.title = title
		self.content = content()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
			content
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
	}
}

struct ExampleAction: View {
	let title: String
	let detail: String
	let icon: String
	let action: () -> Void

	init(_ title: String, _ detail: String, icon: String, action: @escaping () -> Void) {
		self.title = title
		self.detail = detail
		self.icon = icon
		self.action = action
	}

	var body: some View {
		Button(action: action) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				Image(systemName: icon).foregroundStyle(.tint).frame(width: 22)
				VStack(alignment: .leading, spacing: 3) {
					Text(title).font(.headline).foregroundStyle(.tint)
					Text(detail).font(.subheadline).foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
			.contentShape(Rectangle())
		}
		.multilineTextAlignment(.leading)
		.buttonStyle(.plain)
		.accessibilityLabel(title)
		.accessibilityHint(detail)
	}
}

extension QueuedPresentationLifecycle {
	var label: String {
		switch self {
		case .queued: "Queued"
		case .granted: "Granted"
		case .appeared: "Appeared"
		case .dismissing: "Dismissing"
		case .deferred: "Waiting for presenter"
		case .ended(.dismissed): "Dismissed"
		case .ended(.timedOut): "Display timer ended"
		case .ended(.expired): "Expired before appearing"
		case .ended(.interrupted): "Interrupted"
		case .ended(.withdrawn): "Withdrawn"
		case .ended(.presenterRemoved): "Presenter left"
		case .ended(.offscreen): "Room offscreen"
		}
	}
}
