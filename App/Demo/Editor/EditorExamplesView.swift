import ComposableArchitecture
import SwiftUI

struct EditorExamplesView: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("Editors").font(.title2.bold())
			ForEach(store.scope(state: \.editors, action: \.editors)) { editor in
				if editor.state.id != store.unmountedDemoEditorID { EditorRow(store: editor) }
			}
			Button("Queue both editors", systemImage: "square.stack") { store.send(.demo(.queueEditors)) }
				.buttonStyle(.borderedProminent)
		}
	}
}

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
		.queuedSheet(item: $store.scope(\.draft, action: \.draft)) { draftStore in
			EditorSheet(store: draftStore)
		}
		.queuedToasts(items: store.saveNotices) { notice, dismiss in
			StreamScreen.ActivityToast(message: notice.message, dismiss: dismiss)
		}
	}
}
