import ComposableArchitecture
import SwiftUI

struct UnmountedChildDemo: View {
	let store: StoreOf<StreamFeature>

	var body: some View {
		let editor = store.scope(state: \.editors, action: \.editors)
			.first { $0.state.id == store.unmountedDemoEditorID }
		VStack(alignment: .leading, spacing: 10) {
			Text("Child that never mounts").font(.title2.bold())
			if let editor, let draft = editor.draft {
				LabeledContent("Sheet request", value: status(of: draft.id))
				LabeledContent("Child view", value: store.showsDemoEditor ? "Mounted" : "Unmounted")
				LabeledContent("Waiting in this room", value: "\(store.queue.pending.count)")
				if !store.showsDemoEditor {
					Button("Mount child view") { store.send(.demo(.mountDemoEditor)) }
					Button("Withdraw without mounting") { editor.send(.draft(.dismiss)) }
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
