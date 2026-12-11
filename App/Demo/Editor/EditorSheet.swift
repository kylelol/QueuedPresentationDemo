import ComposableArchitecture
import SwiftUI

struct EditorSheet: View {
	let store: StoreOf<EditorDraftFeature>

	var body: some View {
		NavigationStack {
			Form {
				Section("Draft") {
					TextField("Enter a note", text: Binding(
						get: { store.text },
						set: { store.send(.textChanged($0)) }
					), axis: .vertical)
					.lineLimit(2...5)
				}
			}
			.navigationTitle(store.title)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { store.send(.cancelTapped) }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save") { store.send(.saveTapped) }
				}
			}
		}
		.disabled(store.closing)
		.presentationDragIndicator(.visible)
		.presentationDetents([.medium, .large])
	}
}
