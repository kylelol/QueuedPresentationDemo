import ComposableArchitecture
import SwiftUI

struct EditorRow: View {
	@Bindable var store: StoreOf<EditorFeature>

	var body: some View {
		Button {
			store.send(.editTapped)
		} label: {
			LabeledContent(store.owner.name, value: store.savedText.isEmpty ? "No saved text" : store.savedText)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(store.saving != nil)
		.sheet(item: $store.scope(\.$draft, action: \.draft)) { draftStore in
			EditorSheet(store: draftStore)
		}
		.toast(item: $store.scope(\.$saveToast, action: \.saveToast)) { message, dismiss in
			ActivityToast(message: message, dismiss: dismiss)
		}
	}
}
