import ComposableArchitecture
import SwiftUI

struct PlayerView<Details: View>: View {
	@Bindable var store: StoreOf<PlayerFeature>
	let detailsView: (@escaping () -> Void) -> Details

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Label("Stream simulator", systemImage: "waveform")
				.font(.subheadline.weight(.medium))
				.foregroundStyle(.mint)
			Text("Player")
				.font(.largeTitle.weight(.semibold))
			Text("Open player details normally, or request an urgent sheet while toasts are visible.")
				.foregroundStyle(.white.opacity(0.82))
			Button("Open player details", systemImage: "slider.horizontal.3") {
				store.send(.openDetails)
			}
			.buttonStyle(.borderedProminent)
			.tint(.mint)
			.foregroundStyle(.black)
			Button("Interrupt toasts with sheet", systemImage: "rectangle.bottomhalf.inset.filled") {
				store.send(.attentionRequired)
			}
			.buttonStyle(.bordered)
		}
		.padding(20)
		.frame(maxWidth: .infinity, alignment: .leading)
		.foregroundStyle(.white)
		.background(
			LinearGradient(colors: [Color(red: 0.08, green: 0.20, blue: 0.23), Color(red: 0.08, green: 0.12, blue: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing),
			in: RoundedRectangle(cornerRadius: 20)
		)
		.queuedSheet(item: $store.scope(\.details, action: \.details)) { detailsStore in
			let requestID = detailsStore.state.id
			detailsView {
				guard store.details?.id == requestID else { return }
				detailsStore.send(.close)
			}
		}
	}
}
