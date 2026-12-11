import ComposableArchitecture
import SwiftUI

struct StreamScreen: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		NavigationStack {
			ScrollView {
				// All example owners stay mounted while scrolling, except the explicit mount demo.
				VStack(alignment: .leading, spacing: 18) {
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

extension StreamScreen {
	struct ChannelView: View {
		@Bindable var store: StoreOf<ChannelFeature>
		@ScaledMetric(relativeTo: .subheadline) private var buttonWidth = 140.0

		var body: some View {
			ExampleSection("Try toasts") {
				Text("Tap an edge twice to queue two toasts there. Tap the other edge to show both at once.")
					.font(.subheadline)
					.foregroundStyle(.secondary)
				LazyVGrid(columns: [GridItem(.adaptive(minimum: buttonWidth), spacing: 10)], spacing: 10) {
					toastButton("Queue top toast", icon: "arrow.up.to.line", edge: .top)
					toastButton("Queue bottom toast", icon: "arrow.down.to.line", edge: .bottom)
				}
			}
			.toast(item: $store.scope(\.$exampleToast, action: \.exampleToast)) { toast, dismiss in
				ActivityToast(message: toast.title, dismiss: dismiss)
			}
			.toast(item: $store.scope(\.$toast, action: \.toast)) { message, _ in
				DefaultToastBadge(message: message)
			}
			.toast(item: $store.scope(\.$activityToast, action: \.activityToast)) { message, dismiss in
				ActivityToast(message: message, dismiss: dismiss)
			}
		}

		private func toastButton(_ title: String, icon: String, edge: ToastPlacement) -> some View {
			Button {
				store.send(.queueToast(edge))
			} label: {
				VStack(spacing: 6) {
					Image(systemName: icon)
					Text(title).font(.subheadline.bold()).multilineTextAlignment(.center)
				}
				.padding(.horizontal, 6)
				.padding(.vertical, 8)
				.frame(maxWidth: .infinity, minHeight: 60)
				.foregroundStyle(.white)
				.background(Color(red: 0.04, green: 0.38, blue: 0.39), in: RoundedRectangle(cornerRadius: 12))
			}
			.buttonStyle(.plain)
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
