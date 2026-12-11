import ComposableArchitecture
import SwiftUI

struct UnmountedChildDemo: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		let editor = store.scope(state: \.editors, action: \.editors)
			.first { $0.state.id == store.unmountedDemoEditorID }
		VStack(alignment: .leading, spacing: 10) {
			Text("Request a sheet before its editor view exists. Three ready toasts can go first while the sheet waits.")
				.font(.subheadline).foregroundStyle(.secondary)
			if let editor, let request = editor.$draft.entries.first {
				LabeledContent("Sheet request", value: status(of: request.id))
				LabeledContent("Child view", value: store.showsDemoEditor ? "Mounted" : "Unmounted")
				LabeledContent("Waiting in this room", value: "\(store.queue.pending.count)")
				if !store.showsDemoEditor {
					Button("Mount child view") { store.send(.demo(.mountDemoEditor)) }
					Button("Withdraw without mounting") { editor.send(.cancelRequest(request.id)) }
				}
				Text("The toasts can go ahead. Mount the editor within 60 seconds to give its sheet the next eligible turn.")
					.font(.footnote).foregroundStyle(.secondary)
			} else {
				if let editor, store.queue.events.last(where: { $0.request.intent == .edit(editor.owner) })?.phase == .expired {
					LabeledContent("Sheet request", value: "Expired")
					if !store.showsDemoEditor {
						Button("Mount child view") { store.send(.demo(.mountDemoEditor)) }
					}
				}
				Button("Request unmounted sheet and queue 3 toasts") { store.send(.demo(.unmountedChild)) }
					.disabled(editor?.state.isIdle == false)
			}

			if let editor, store.showsDemoEditor { EditorRow(store: editor) }
		}
		.buttonStyle(.bordered)
	}

	private func status(of id: UUID) -> String {
		if store.queue.activeModal?.id == id { return "Granted" }
		return store.queue.availablePresenterIDs.contains(id) ? "Eligible" : "Waiting for child view"
	}
}
