import ComposableArchitecture
import SwiftUI

struct EditorExamplesView: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("Queue both editors. Save or cancel Editor A to open Editor B with its own draft.")
				.font(.subheadline).foregroundStyle(.secondary)
			ForEach(store.scope(state: \.editors, action: \.editors)) { editor in
				if editor.state.id != store.unmountedDemoEditorID { EditorRow(store: editor) }
			}
			Button("Queue both editors", systemImage: "square.stack") { store.send(.demo(.queueEditors)) }
				.buttonStyle(.borderedProminent)
		}
	}
}
