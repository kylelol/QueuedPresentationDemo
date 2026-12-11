import ComposableArchitecture
import Foundation

extension Reducer {
	/// Schedules this screen's declared presentations after its feature reducers handle each action.
	/// Apply request-producing modifiers before this one so their requests are seen on the same action.
	func presentationQueue<Feature, Intent>(
		_ state: WritableKeyPath<State, PresentationQueueFeature<Intent>.State>,
		action: CaseKeyPath<Action, PresentationQueueFeature<Intent>.Action>,
		presentations: PresentationDeclarations<Feature, Intent>
	) -> some Reducer<State, Action> where Feature.State == State, Feature.Action == Action {
		WithPresentationQueue(base: self, state: state, action: action, presentations: presentations)
	}
}

private struct WithPresentationQueue<Feature: Reducer, Intent: QueuedPresentationIntent>: Reducer {
	typealias State = Feature.State
	typealias Action = Feature.Action
	typealias Queue = PresentationQueueFeature<Intent>
	private let queue: WritableKeyPath<State, Queue.State>
	private let route: AnyCasePath<Action, Queue.Action>
	private let features: Reduce<State, Action>
	private let presentationOwners: (State) -> [PresentationOwner<Action, Intent>]
	private let dismissingSheet: (State, Action) -> UUID?

	init(
		base: some Reducer<State, Action>,
		state: WritableKeyPath<State, Queue.State>, action: CaseKeyPath<Action, Queue.Action>,
		presentations: PresentationDeclarations<Feature, Intent>
	) {
		queue = state
		route = AnyCasePath(action)
		presentationOwners = presentations.owners
		dismissingSheet = presentations.dismissingSheet
		features = presentations.install(Reduce(base))
	}

	var body: some Reducer<State, Action> {
		Reduce { state, action in
			// While hidden, discard only newly created entries on each action. This also
			// lets sibling cleanup actions run without scheduling each other again.
			let wasOffscreen = state[keyPath: queue].visibility == .offscreen
			let hiddenIDs = wasOffscreen ? Set(presentationOwners(state).flatMap { $0.requests.map(\.id) }) : []
			let eventCount = state[keyPath: queue].events.count
			let closingID = state[keyPath: queue].dismissingModalID
			let registration = state[keyPath: queue].activeModal.flatMap { modal in
				modal.kind == .sheet ? state[keyPath: queue].registrations[id: modal.id] : nil
			}
			let previousGrant = registration.flatMap { sheetGrant(for: $0, in: presentationOwners(state)) }

			let scheduler = Queue()
			var queueAction = route.extract(from: action)
			if queueAction == nil, let modal = state[keyPath: queue].activeModal, modal.kind == .sheet,
			   dismissingSheet(state, action) == modal.id {
				// The child dismissed itself. A mounted sheet holds its slot through native onDismiss.
				queueAction = .dismissModal(modal.id)
			}
			let queueEffect = queueAction.map {
				scheduler._reduce(into: &state[keyPath: queue], action: $0).map(route.embed)
			} ?? .none
			let featureEffect = features._reduce(into: &state, action: action)
			let owners = presentationOwners(state)
			let changes = reconcile(owners, hiddenIDs: hiddenIDs,
									eventCount: eventCount, closingID: closingID, queue: &state[keyPath: queue])
			// The parent can replace an owner without running its reducer. Retained snapshots
			// must not keep that owner's dismiss callback or any of its child effects alive.
			if let registration, let previousGrant, sheetGrant(for: registration, in: owners) !== previousGrant {
				previousGrant.invalidate()
				return .merge(changes, featureEffect, queueEffect, .cancel(id: previousGrant.effectID))
			}
			return .merge(changes, featureEffect, queueEffect)
		}
	}

	private func sheetGrant(for registration: Queue.Registration, in owners: [PresentationOwner<Action, Intent>]) -> QueuedSheetGrant? {
		owners.first { $0.id == registration.ownerID }?.sheetGrant(registration.id)
	}

	private func reconcile(_ owners: [PresentationOwner<Action, Intent>], hiddenIDs: Set<UUID>,
						   eventCount: Int, closingID: UUID?, queue: inout Queue.State) -> Effect<Action> {
		if queue.visibility == .offscreen {
			let cleanups = owners.flatMap { owner in
				owner.requests.compactMap { request -> Effect<Action>? in
					guard !hiddenIDs.contains(request.id) else { return nil }
					return .send(owner.lifecycle(request.id, .ended(.offscreen)))
				}
			}
			return .concatenate(cleanups)
		}

		let scheduler = Queue()
		let currentIDs = Set(owners.flatMap { $0.requests.map(\.id) })
		var effects: [Effect<Action>] = []
		let withdrawn = queue.registrations.ids.elements.filter { !currentIDs.contains($0) && queue.dismissingModalID != $0 }
		if !withdrawn.isEmpty {
			effects.append(scheduler.withdraw(withdrawn, in: &queue).map(route.embed))
		}
		for owner in owners {
			for request in owner.requests {
				let registration = Queue.Registration(id: request.id, ownerID: owner.id, responseCase: owner.responseCase, intent: request.intent)
				guard queue.registrations[id: request.id] != registration else { continue }
				effects.append(scheduler.submit(request.intent, id: request.id, source: request.source, in: &queue).map(route.embed))
				if queue.isGranted(request.id) || queue.pending.contains(where: { $0.id == request.id }) {
					queue.registrations[id: request.id] = registration
				}
			}
		}

		let ownersByID = Dictionary(owners.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		var notifications: [Effect<Action>] = []
		for event in queue.events.dropFirst(eventCount) {
			let id = event.request.id
			guard let ownerID = queue.registrations[id: id]?.ownerID else { continue }
			let owner = ownersByID[ownerID]
			if let response = event.response, let action = owner?.respond(id, response) {
				notifications.append(.send(action))
			}
			if let phase = event.phase.lifecycle {
				if let owner { notifications.append(.send(owner.lifecycle(id, phase))) }
				if case .ended = phase { queue.registrations.remove(id: id) }
			}
		}
		if let id = queue.dismissingModalID, id != closingID,
		   let ownerID = queue.registrations[id: id]?.ownerID, let owner = ownersByID[ownerID] {
			notifications.append(.send(owner.lifecycle(id, .dismissing)))
		}
		return .merge(.concatenate(notifications), .merge(effects))
	}
}
