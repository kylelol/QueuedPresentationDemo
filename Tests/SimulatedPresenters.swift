import ComposableArchitecture
import Foundation
@testable import QueuedPresentationDemo

extension StreamFeature.State {
	// Mirrors the declarations on a visible room's child views. Tests send the same ID snapshot as the host.
	var simulatedPresenterIDs: Set<UUID> {
		let channel = room.conversation.channel
		var ids = Set([
			player.details?.id, channel.toast?.id, channel.chat.toast?.id,
			channel.chat.alert?.id, channel.chat.unreadPrompt?.id
		].compactMap { $0 })
		ids.formUnion(channel.activities.ids)
		for editor in editors where editor.id != unmountedDemoEditorID || showsDemoEditor {
			if let draft = editor.draft { ids.insert(draft.id) }
			ids.formUnion(editor.saveNotices.ids)
		}
		return ids
	}
}

@MainActor
extension Store where State == StreamFeature.State, Action == StreamFeature.Action {
	func reportVisiblePresenters() {
		send(.queue(.presentersChanged(state.simulatedPresenterIDs)))
	}
}
