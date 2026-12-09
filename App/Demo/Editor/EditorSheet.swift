import ComposableArchitecture
import SwiftUI

struct EditorSheet: View {
	let store: StoreOf<EditorDraftFeature>

	var body: some View {
		let requestID = store.state.id
		NavigationStack {
			Form {
				Section("Draft") {
					TextField("Enter a note", text: Binding(
						get: { store.text },
						set: { store.send(.textChanged(requestID, $0)) }
					), axis: .vertical)
					.lineLimit(2...5)
				}
			}
			.navigationTitle(store.title)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { store.send(.cancelTapped(requestID)) }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save") { store.send(.saveTapped(requestID)) }
				}
			}
		}
		.disabled(store.closing)
		.presentationDragIndicator(.visible)
		.presentationDetents([.medium, .large])
	}
}
