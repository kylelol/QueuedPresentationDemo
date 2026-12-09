import ComposableArchitecture
import SwiftUI

struct StreamPagesScreen: View {
	let store: StoreOf<StreamPagesFeature>

	var body: some View {
		let pages = Array(store.scope(state: \.pages, action: \.pages))
		let selection = Binding(get: { store.selectedID }, set: { store.send(.select($0)) })
		VStack(spacing: 0) {
			Picker("Stream room", selection: selection) {
				ForEach(store.pages) { page in
					Text(page.title).tag(page.id)
				}
			}
			.pickerStyle(.segmented)
			.padding(.horizontal)
			.padding(.vertical, 8)

			TabView(selection: selection) {
				ForEach(pages) { page in
					StreamScreen(store: page)
						.queuedPresentationHost(
							page.scope(state: \.queue, action: \.queue),
							isSelected: store.selectedID == page.state.id
						)
						.tag(page.state.id)
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .never))
		}
		.onAppear { store.send(.appeared) }
	}
}
