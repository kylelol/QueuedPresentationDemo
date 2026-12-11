import ComposableArchitecture
import SwiftUI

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
