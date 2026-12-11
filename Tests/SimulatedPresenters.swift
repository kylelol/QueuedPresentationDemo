import ComposableArchitecture
import Foundation
@testable import QueuedPresentationDemo

extension StreamFeature.State {
	var simulatedPresenterIDs: Set<UUID> {
		let channel = room.conversation.channel
		var ids = Set(player.$details.entries.map(\.id))
		ids.formUnion(header.$notice.entries.map(\.id))
		ids.formUnion(channel.chat.$alert.entries.map(\.id))
		ids.formUnion(channel.chat.$unreadPrompt.entries.map(\.id))
		ids.formUnion(channel.chat.$toast.entries.map(\.id))
		ids.formUnion(channel.$toast.entries.map(\.id))
		ids.formUnion(channel.$exampleToast.entries.map(\.id))
		ids.formUnion(channel.$activityToast.entries.map(\.id))
		for editor in editors where editor.id != unmountedDemoEditorID || showsDemoEditor {
			ids.formUnion(editor.$draft.entries.map(\.id))
			ids.formUnion(editor.$saveToast.entries.map(\.id))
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

extension StreamPresentationQueue.State {
	var invalidatedIDs: Set<UUID> {
		Set(events.lazy.filter { $0.phase == .expired || $0.phase == .cancelled }.map(\.request.id))
	}
}
