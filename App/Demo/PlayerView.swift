import ComposableArchitecture
import SwiftUI

struct PlayerView<Details: View>: View {
	@Bindable var store: StoreOf<PlayerFeature>
	let detailsView: (@escaping () -> Void) -> Details

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			ExampleAction("Queue player sheet", "Open player details. Inside, try queuing another presentation while the sheet is visible.", icon: "rectangle.bottomhalf.inset.filled") {
				store.send(.openDetails)
			}
			Divider()
			ExampleAction("Queue urgent sheet", "A high-priority request can jump ahead of waiting items and interrupt visible toasts.", icon: "exclamationmark.circle") {
				store.send(.attentionRequired)
			}
		}
		.sheet(item: $store.scope(\.$details, action: \.details)) { detailsStore in
			detailsView { detailsStore.send(.close) }
		}
	}
}
