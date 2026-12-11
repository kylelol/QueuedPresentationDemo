import ComposableArchitecture
import SwiftUI

struct RoomHeaderView: View {
	let title: String
	@Bindable var store: StoreOf<RoomHeaderFeature>

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(title)
				.font(.title3.bold())
				.accessibilityAddTraits(.isHeader)
				.queuedInline(item: $store.scope(\.$notice, action: \.notice)) { header, item in
					VStack(alignment: .leading, spacing: 6) {
						header
						if let item {
							switch item.value {
							case .offline:
								Label(item.value.title, systemImage: "wifi.slash")
							case .mention:
								Label(item.value.title, systemImage: "at")
								Button("Mark read") { item.send(.acknowledge) }
									.buttonStyle(.borderedProminent)
							}
						}
					}
				}
			Text("Go offline, then show a mention. Mark it read to see which message returns.")
				.font(.subheadline)
				.foregroundStyle(.secondary)
			HStack {
				Button(store.isOnline ? "Go offline" : "Reconnect") {
					store.send(.connectionChanged(isOnline: !store.isOnline))
				}
				Button("Show urgent mention") { store.send(.mentionReceived) }
			}
			.buttonStyle(.bordered)
			if store.mentionsRead > 0 {
				Text("Mentions marked read: \(store.mentionsRead)")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
	}
}
