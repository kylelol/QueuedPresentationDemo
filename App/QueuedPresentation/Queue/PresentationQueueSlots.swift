import ComposableArchitecture
import Foundation

extension PresentationQueueFeature {
	// An inline request can be suspended and granted again. Only its current turn can act.
	struct Turn: Equatable, Hashable, Sendable {
		let requestID: UUID
		let id: UUID
	}

	enum SlotEvent: Equatable, Sendable {
		case mounted(Kind, UUID)
		case unmounted(Kind, UUID)
		case appeared(Turn, PresentationSource)
		case interaction(Turn, Intent.Response)
		case exitCompleted(Turn)
	}

	struct CooldownID: Hashable {
		let queueID: UUID
		let id: UUID
	}

	func handleSlot(_ event: SlotEvent, in state: inout State) -> Effect<Action> {
		switch event {
		case let .mounted(kind, token):
			guard state.visibility == .selected,
				  state.mountedSlots[kind, default: []].insert(token).inserted else { return .none }
			return reconcilePresenters(in: &state)

		case let .unmounted(kind, token):
			guard state.mountedSlots[kind]?.remove(token) != nil,
				  state.mountedSlots[kind]?.isEmpty == true else { return .none }
			state.mountedSlots[kind] = nil
			// No animation callback is guaranteed once the entire renderer has gone away.
			if let id = state.exiting.keys.first(where: { state.grantedRequest($0)?.kind == kind }),
			   state.mountedModalID != id, let turn = state.currentTurn(id) {
				return finishExit(turn, in: &state)
			}
			if kind == .overlayAlert, let modal = state.activeModal, modal.kind == kind, state.hasAppeared(modal) {
				_ = state.release(modal.id)
				return schedule(recording: [Event(request: modal, phase: .presenterRemoved)], in: &state)
			}
			return reconcilePresenters(in: &state)

		case let .appeared(turn, site):
			let id = turn.requestID
			guard state.visibility == .selected, state.currentTurn(id) == turn,
				  let request = state.grantedRequest(id), state.exiting[id] == nil else { return .none }
			switch request.kind {
			case .inline:
				return .send(.inlineAppeared(id: id, grantID: turn.id, site: site))
			case .toast:
				return .concatenate(.send(.presenterAttached(id, at: site)), .send(.toastAppeared(id)))
			case .sheet, .alert:
				state.mountedModalID = id
				fallthrough
			case .overlayAlert:
				return .concatenate(.send(.presenterAttached(id, at: site)), .send(.modalAppeared(id)))
			}

		case let .interaction(turn, response):
			let id = turn.requestID
			guard state.visibility == .selected, state.currentTurn(id) == turn, state.exiting[id] == nil,
				  state.dismissingModalID != id, let request = state.grantedRequest(id),
				  request.intent.accepts(response), state.hasAppeared(request) else { return .none }
			state.responses[id] = response
			let interaction = record([Event(request: request, phase: .interacted, response: response)], in: &state)
			return .merge(interaction, beginExit(turn, reason: .dismissed, in: &state))

		case let .exitCompleted(turn):
			guard state.currentTurn(turn.requestID) == turn else { return .none }
			if state.mountedModalID == turn.requestID, state.modalDismissal != nil {
				return .send(.finished(turn.requestID))
			}
			guard state.exiting[turn.requestID] != nil else { return .none }
			return finishExit(turn, in: &state)
		}
	}

	func displayTimer(for request: Request, turnID: UUID, queueID: UUID) -> Effect<Action> {
		guard let duration = request.intent.timing.duration else { return .none }
		let deadline = clock.now.advanced(by: duration)
		return .run { [clock] send in
			try await clock.sleep(until: deadline)
			if case .toast = request.kind {
				await send(.toastTimedOut(request.id))
			} else {
				await send(.displayElapsed(Turn(requestID: request.id, id: turnID)))
			}
		}
		.cancellable(id: DisplayID(queueID: queueID, attemptID: turnID))
	}

	func beginExit(_ turn: Turn, reason: QueuedPresentationLifecycle.EndReason, in state: inout State) -> Effect<Action> {
		let id = turn.requestID
		guard state.exiting[id] == nil, state.dismissingModalID != id,
			  let request = state.grantedRequest(id) else { return .none }
		state.exiting[id] = reason
		if state.mountedModalID == id {
			return .merge(dismissModal(id, in: &state), .cancel(id: DisplayID(queueID: state.queueID, attemptID: turn.id)))
		}
		// Distributed toast and overlay renderers keep the slot until removal completes.
		if state.mountedSlots[request.kind] != nil {
			switch request.kind {
			case .toast, .overlayAlert:
				return .cancel(id: DisplayID(queueID: state.queueID, attemptID: turn.id))
			default: break
			}
		}
		return finishExit(turn, in: &state)
	}

	func finishExit(_ turn: Turn, in state: inout State) -> Effect<Action> {
		guard let reason = state.exiting.removeValue(forKey: turn.requestID),
			  let request = state.release(turn.requestID) else { return .none }
		var effects: [Effect<Action>] = []
		if case .inline = request.kind, request.intent.timing.duration != nil {
			effects.append(.cancel(id: DisplayID(queueID: state.queueID, attemptID: turn.id)))
		}
		let delay = request.intent.timing.cooldown
		if delay > .zero {
			state.coolingDown[request.kind] = turn.id
			let deadline = clock.now.advanced(by: delay)
			effects.append(.run { [clock] send in
				try await clock.sleep(until: deadline)
				await send(.cooldownElapsed(request.kind, turn.id))
			}.cancellable(id: CooldownID(queueID: state.queueID, id: turn.id)))
		}
		let event = Event(request: request, phase: reason == .timedOut ? .timedOut : .finished)
		effects.append(schedule(recording: [event], in: &state))
		return .merge(effects)
	}
}

extension PresentationQueueFeature.State {
	func currentTurn(_ id: UUID) -> PresentationQueueFeature<Intent>.Turn? {
		guard isGranted(id) else { return nil }
		return .init(requestID: id, id: inlineGrantID(for: id) ?? id)
	}

	func hasAppeared(_ request: PresentationQueueFeature<Intent>.Request) -> Bool {
		switch request.kind {
		case let .inline(slot): inlineGrants[slot]?.appeared == true
		case .toast: displayedToasts.contains(request.id)
		default: events.contains { $0.request.id == request.id && $0.phase == .appeared }
		}
	}
}
