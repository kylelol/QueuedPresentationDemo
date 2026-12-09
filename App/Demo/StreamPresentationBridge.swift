import ComposableArchitecture
import Foundation

/// Reconcile child destinations around each reducer action, including actions sent by effects.
struct StreamPresentationBridge<Base: Reducer>: Reducer
where Base.State == StreamFeature.State, Base.Action == StreamFeature.Action {
	typealias State = StreamFeature.State
	typealias Action = StreamFeature.Action
	let base: Base

	init(@ReducerBuilder<State, Action> _ base: () -> Base) { self.base = base() }

	private struct Snapshot: Equatable {
		let destinations: [OwnedPresentation]
		let isOffscreen: Bool
		let eventCount: Int
		let closingID: UUID?
		let hasVisited: Bool

		init(_ state: State) {
			destinations = state.ownedPresentations
			isOffscreen = state.queue.visibility == .offscreen
			eventCount = state.queue.events.count
			closingID = state.queue.dismissingModalID
			hasVisited = state.hasVisited
		}
	}

	var body: some Reducer<State, Action> {
		base.onChange(of: Snapshot.init) { previous, state in
			reconcile(previous, with: &state)
		}
	}

	private func reconcile(_ previous: Snapshot, with state: inout State) -> Effect<Action> {
		let after = state.ownedPresentations
		if state.queue.visibility == .offscreen {
			// On departure discard every destination. While hidden, discard only new IDs
			// so processing one owner's cleanup does not enqueue cleanup for its siblings again.
			let existing = previous.isOffscreen ? Set(previous.destinations.map(\.id)) : []
			let cleanups = after.compactMap { item -> Effect<Action>? in
				guard !existing.contains(item.id), let action = state.cleanupAction(for: item.intent, id: item.id)
				else { return nil }
				return .send(action)
			}
			return .merge(cleanups)
		}
		let scheduler = PresentationQueueFeature()
		var effects: [Effect<Action>] = []

		for old in previous.destinations where !after.contains(where: { $0.id == old.id }) {
			// A native dismiss already in progress still owns its slot until its callback.
			guard state.queue.dismissingModalID != old.id else { continue }
			effects.append(scheduler.withdraw(old.id, in: &state.queue).map { .queue($0) })
		}
		for item in after {
			// First visits can also arrive with seeded destination state.
			if previous.destinations.contains(item) {
				guard !previous.hasVisited, state.hasVisited,
					  !state.queue.events.contains(where: { $0.request.id == item.id }) else { continue }
			}
			effects.append(scheduler.submit(item.intent, id: item.id, source: item.source, in: &state.queue).map { .queue($0) })
		}

		if let modal = state.queue.activeModal, case let .edit(owner) = modal.intent,
		   state.queue.dismissingModalID == modal.id, previous.closingID != modal.id, state.editors[id: owner.id] != nil {
			effects.append(.send(.editors(.element(id: owner.id, action: .closing(modal.id)))))
		}

		let transitions = state.queue.events[previous.eventCount...]
		for event in transitions {
			switch event.phase {
			case .cancelled, .expired, .withdrawn, .finished:
				// The accepted overlay button will clear its own state in .presented.
				if event.request.kind == .overlayAlert, transitions.contains(where: {
					$0.request.id == event.request.id && $0.phase == .interacted
				}) { continue }
				if let cleanup = state.cleanupAction(for: event.request.intent, id: event.request.id) {
					effects.append(.send(cleanup))
				}
			default:
				break
			}
		}
		return .merge(effects)
	}
}

private extension StreamFeature.State {
	var ownedPresentations: [OwnedPresentation] {
		player.ownedPresentations + room.conversation.channel.chat.ownedPresentations
			+ room.conversation.channel.ownedPresentations + editors.flatMap(\.ownedPresentations)
	}

	func cleanupAction(for intent: StreamPresentationIntent, id: UUID) -> StreamFeature.Action? {
		// Resolve from current identity. A callback from an old sheet cannot clear its replacement.
		switch intent {
		case .reconnectChat, .chatSynced, .reviewUnreadMessages:
			guard room.conversation.channel.chat.ownedPresentations.contains(where: { $0.id == id }) else { return nil }
			return .chat(.presentationEnded(id))
		case .playerDetails, .playerNeedsAttention:
			guard player.details?.id == id else { return nil }
			return .player(.presentationEnded(id))
		case .messagePinned:
			return .channel(.presentationEnded(id))
		case .edit, .activity:
			if let editor = editors.first(where: { $0.ownedPresentations.contains { $0.id == id } }) {
				return .editors(.element(id: editor.id, action: .presentationEnded(id)))
			}
			if room.conversation.channel.activities[id: id] != nil { return .channel(.presentationEnded(id)) }
			return nil
		}
	}
}
