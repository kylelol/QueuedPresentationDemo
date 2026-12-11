import ComposableArchitecture
import SwiftUI

struct PlayerDetailsView: View {
	let store: StoreOf<StreamFeature>
	let dismiss: () -> Void

	var body: some View {
		NavigationStack {
			List {
				Section("Editors") {
					Button("Queue both editors") { store.send(.demo(.queueEditors)) }
					if let editor = store.editors.first(where: { $0.owner.name == "Editor B" }) {
						Button("Remove Editor B") { store.send(.removeEditor(editor.id)) }
					}
				}
				Section("Stream events") {
					Button("Schedule background sync", systemImage: "arrow.triangle.2.circlepath") {
						store.send(.chat(.listenForSync))
					}
					Button("Queue channel toast", systemImage: "pin") { store.send(.channel(.messagePinned)) }
					Button("Queue both toasts", systemImage: "rectangle.split.1x2") { store.send(.demo(.bothToasts)) }
					Button("Disconnect chat", systemImage: "bolt.slash") { store.send(.chat(.disconnected)) }
					Button("Reconnect chat", systemImage: "arrow.clockwise") { store.send(.chat(.reconnected)) }
				}
				Section {
					LabeledContent("Completed syncs", value: "\(store.room.conversation.channel.chat.syncCount)")
					LabeledContent("Chat alert request", value: store.room.conversation.channel.chat.$alert.entries.isEmpty ? "None" : "Requested")
					LabeledContent("Chat alert destination", value: store.room.conversation.channel.chat.alert == nil ? "None" : "Granted")
					LabeledContent("Channel toast lifecycle", value: store.room.conversation.channel.lastToastLifecycle?.label ?? "None")
					LabeledContent("Channel toast request", value: store.room.conversation.channel.$toast.entries.isEmpty ? "None" : "Requested")
					LabeledContent("Channel toast destination", value: store.room.conversation.channel.toast ?? "None")
					LabeledContent("Waiting requests", value: "\(store.queue.pending.count)")
				} footer: {
					Text("A simulated sync completes after six seconds. Close the sheet to see the queued toast.")
				}
				Button("Close player details", action: dismiss)
			}
			.navigationTitle("Player details")
			.navigationBarTitleDisplayMode(.inline)
		}
		.presentationDragIndicator(.visible)
		.presentationDetents([.medium, .large])
	}
}
