import ComposableArchitecture
import Foundation

enum ModalDismissal: Equatable { case native, withdrawal }

@Reducer
struct PresentationQueueFeature<Intent: QueuedPresentationIntent> {
	typealias Placement = ToastPlacement
	typealias Kind = QueuedPresentationKind
	typealias Priority = QueuedPresentationPriority

	enum Visibility: Equatable { case selected, awaitingDismissal, offscreen }

	struct Request: Equatable, Identifiable, Sendable {
		let id: UUID
		let intent: Intent
		let kind: Kind
		let priority: Priority
		let interruptsVisibleToasts: Bool
		let source: PresentationSource

		init(id: UUID, intent: Intent, kind: Kind, priority: Priority,
			 interruptsVisibleToasts: Bool = false, source: PresentationSource) {
			self.id = id
			self.intent = intent
			self.kind = kind
			self.priority = priority
			self.interruptsVisibleToasts = kind == .sheet && interruptsVisibleToasts
			self.source = source
		}
	}

	struct Event: Equatable, Sendable {
		enum Phase: String, Sendable {
			case requested, granted, deferred, finished, withdrawn, expired, cancelled, escalated, coalesced, interacted
			case appeared, timedOut = "timed out", presenterRemoved = "presenter removed"
			case presenterAttached = "presenter attached"
		}
		let request: Request
		let phase: Phase
		let source: PresentationSource
		let modifierSite: PresentationSource?
		let response: Intent.Response?

		init(request: Request, phase: Phase, source: PresentationSource? = nil, modifierSite: PresentationSource? = nil, response: Intent.Response? = nil) {
			self.request = request
			self.phase = phase
			self.source = source ?? request.source
			self.modifierSite = modifierSite
			self.response = response
		}

		var summary: String {
			"\(phase.rawValue.capitalized) \(request.intent.title) · \(request.kind.label)"
		}

		var diagnostics: String {
			let origin = "Request site · \(source.description)"
			guard let modifierSite else { return origin }
			return "\(origin)\nModifier site · \(modifierSite.description)"
		}
	}

	/// Remember the last declared intent even if the scheduler coalesced a promotion.
	struct Registration: Identifiable, Equatable {
		let id: UUID
		let ownerID: PresentationOwnerID
		let responseCase: PartialCaseKeyPath<Intent.Response>?
		let intent: Intent
	}

	@ObservableState
	struct State: Equatable {
		let queueID: UUID
		var visibility: Visibility

		init(queueID: UUID = UUID(), visibility: Visibility = .selected) {
			self.queueID = queueID
			self.visibility = visibility
		}
		// Screen-local occurrence → wrapper identity, retained through native dismissal.
		var registrations: IdentifiedArrayOf<Registration> = []
		var availablePresenterIDs: Set<UUID> = []
		// Keep each original deadline through mount changes and in-place priority promotions.
		var deadlines: [UUID: AnyClock<Duration>.Instant] = [:]
		var activeModal: Request?
		var mountedModalID: UUID?
		var modalDismissal: ModalDismissal?
		var dismissingModalID: UUID? { modalDismissal == nil ? nil : activeModal?.id }
		var displayedToasts: Set<UUID> = []
		var activeToasts: [Placement: Request] = [:]
		var pending: [Request] = []
		// This visit’s event history is also its ledger of consumed attempt IDs.
		var events: [Event] = []
		var interactionCount: Int { events.count { $0.phase == .interacted } }
		func outstanding(_ intent: Intent) -> Request? {
			outstanding(where: { $0.intent == intent })
		}

		fileprivate func outstanding(where matches: (Request) -> Bool) -> Request? {
			granted(where: matches) ?? pending.first(where: matches)
		}

		fileprivate func granted(where matches: (Request) -> Bool) -> Request? {
			if let modal = activeModal, modal.id != dismissingModalID, matches(modal) { return modal }
			return activeToasts.values.first(where: matches)
		}

		func grantedRequest(_ id: UUID) -> Request? {
			if let activeModal, activeModal.id == id { return activeModal }
			return activeToasts.values.first { $0.id == id }
		}

		func isGranted(_ id: UUID) -> Bool {
			grantedRequest(id) != nil
		}

		fileprivate mutating func release(_ id: UUID) -> Request? {
			if let modal = activeModal, modal.id == id {
				activeModal = nil
				mountedModalID = nil
				modalDismissal = nil
				return modal
			}
			guard let edge = activeToasts.first(where: { $0.value.id == id })?.key else { return nil }
			return activeToasts.removeValue(forKey: edge)
		}

		fileprivate mutating func admitPending() -> [Event] {
			guard visibility == .selected, activeModal == nil, !pending.isEmpty else { return [] }
			var transitions: [Event] = []
			// Pending retains arrival order. Skip occupied edges within each priority.
			// The first pending modal takes precedence over candidates behind it.
			admission: for priority in [Priority.high, .normal] {
				for request in pending where request.priority == priority && availablePresenterIDs.contains(request.id) {
					switch request.kind {
					case .sheet, .alert, .overlayAlert:
						// A toast admitted earlier in this pass gets a chance to display.
						if request.interruptsVisibleToasts && transitions.isEmpty {
							for edge in [Placement.top, .bottom] {
								if let toast = activeToasts.removeValue(forKey: edge) {
									transitions.append(Event(request: toast, phase: .cancelled))
								}
							}
						}
						if activeToasts.isEmpty {
							activeModal = request
							transitions.append(Event(request: request, phase: .granted))
						}
						break admission
					case let .toast(edge):
						if activeToasts[edge] == nil {
							activeToasts[edge] = request
							transitions.append(Event(request: request, phase: .granted))
						}
					}
				}
			}
			let grantedIDs = Set(transitions.lazy.filter { $0.phase == .granted }.map(\.request.id))
			if !grantedIDs.isEmpty {
				pending.removeAll { grantedIDs.contains($0.id) }
			}
			return transitions
		}
	}

	enum Action: Equatable {
		case command(PresentationCommand<Intent>)
		case resumeAdmissions, endVisit
		case presentersChanged(Set<UUID>)
		case toastAppeared(UUID), toastTimedOut(UUID)
		case modalPresenterMounted(UUID), modalAppeared(UUID)
		case presenterAttached(UUID, at: PresentationSource)
		case dismissModal(UUID)
		case alertButtonTapped(UUID, Intent.Response)
		case finished(UUID)
		case expired(UUID)

	}

	static var toastDuration: Duration { .seconds(4) }
	static var pendingLifetime: Duration { .seconds(60) }
	@Dependency(\.uuid) var uuid
	@Dependency(\.presentationClock) var clock
	@Dependency(QueueAnalytics<Intent>.self) var analytics

	private struct DisplayID: Hashable {
		let queueID: UUID
		let attemptID: UUID
	}

	private struct ExpiryID: Hashable {
		let queueID: UUID
		let attemptID: UUID
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			guard state.visibility != .offscreen else { return .none }
			switch action {
			case .endVisit:
				guard state.visibility == .awaitingDismissal, state.mountedModalID == nil else { return .none }
				let queueID = state.queueID
				let expiryTimers = state.deadlines.keys.map { Effect<Action>.cancel(id: ExpiryID(queueID: queueID, attemptID: $0)) }
				let displayTimers = state.displayedToasts.map { Effect<Action>.cancel(id: DisplayID(queueID: queueID, attemptID: $0)) }
				state = State(queueID: queueID, visibility: .offscreen)
				return .merge(expiryTimers + displayTimers)

			case .resumeAdmissions:
				return schedule(in: &state)

			case let .presentersChanged(ids):
				guard ids != state.availablePresenterIDs else { return .none }
				state.availablePresenterIDs = ids
				return reconcilePresenters(in: &state)

			case let .command(.submit(intents, source)):
				var effects: [Effect<Action>] = []
				for intent in intents {
					effects.append(submit(intent, source: source, in: &state))
				}
				return .merge(effects)

			case let .command(.withdraw(intent)):
				guard let request = state.outstanding(intent) else { return .none }
				return withdraw([request.id], in: &state)

			case let .toastAppeared(id):
				guard let request = state.activeToasts.values.first(where: { $0.id == id }),
					  state.displayedToasts.insert(id).inserted else { return .none }
				let appearance = record([Event(request: request, phase: .appeared)], in: &state)
				let timer = Effect<Action>.run { [clock] send in
					try await clock.sleep(for: Self.toastDuration)
					await send(.toastTimedOut(id))
				}
				.cancellable(id: DisplayID(queueID: state.queueID, attemptID: id))
				return .merge(appearance, timer)

			case let .toastTimedOut(id):
				guard state.displayedToasts.contains(id), let request = state.release(id) else { return .none }
				return schedule(after: Event(request: request, phase: .timedOut), in: &state)

			case let .modalPresenterMounted(id):
				if state.activeModal?.id == id { state.mountedModalID = id }
				return .none

			case let .modalAppeared(id):
				guard let modal = state.activeModal, modal.id == id, state.modalDismissal == nil,
					  state.events.last(where: { $0.request.id == id && ($0.phase == .granted || $0.phase == .appeared) })?.phase == .granted
				else { return .none }
				return record([Event(request: modal, phase: .appeared)], in: &state)

			case let .presenterAttached(id, site):
				guard let grant = state.grantedRequest(id), state.dismissingModalID != id else { return .none }
				let event = Event(request: grant, phase: .presenterAttached, modifierSite: site)
				guard !state.events.contains(event) else { return .none }
				return record([event], in: &state)

			case let .dismissModal(id):
				return dismissModal(id, in: &state)

			case let .alertButtonTapped(id, response):
				guard let active = state.activeModal, active.id == id,
					  (active.kind == .alert && state.mountedModalID == id || active.kind == .overlayAlert),
					  active.intent.accepts(response),
					  state.modalDismissal != .withdrawal,
					  !state.events.contains(where: { $0.request.id == id && $0.phase == .interacted }) else { return .none }
				let interaction = record([Event(request: active, phase: .interacted, response: response)], in: &state)
				let dismissal = dismissModal(id, in: &state)
				return .merge(interaction, dismissal)

			case let .finished(id):
				let wasWithdrawn = state.activeModal?.id == id && state.modalDismissal == .withdrawal
				guard let request = state.release(id) else { return .none }
				return schedule(after: Event(request: request, phase: wasWithdrawn ? .withdrawn : .finished), in: &state)

			case let .expired(id):
				return removePending(id, phase: .expired, in: &state)
			}
		}
	}

	private func dismissModal(_ id: UUID, in state: inout State) -> Effect<Action> {
		guard let active = state.activeModal, active.id == id, state.modalDismissal == nil else { return .none }
		if state.mountedModalID != id {
			// Only a mounted native presenter can deliver a future dismissal callback.
			_ = state.release(id)
			return schedule(after: Event(request: active, phase: .finished), in: &state)
		}
		state.modalDismissal = .native
		return .none
	}

	func submit(_ intent: Intent, id: UUID? = nil, source: PresentationSource, in state: inout State) -> Effect<Action> {
		// A newly submitted occurrence cannot coalesce into one whose timer is already due.
		let expired = takeExpired(in: &state)
		// An owner advertises its own occurrence ID. Merging different owner IDs would orphan its presenter.
		func matchesOwner(_ request: Request) -> Bool { id == nil || id == request.id }
		if let existing = state.outstanding(where: { request in
			matchesOwner(request) && ((intent.coalesces && request.intent == intent) || request.intent.supersedes(intent))
		}) {
			return schedule(recording: expired + [Event(request: existing, phase: .coalesced, source: source)], in: &state)
		}
		func superseded(_ request: Request) -> Bool { matchesOwner(request) && intent.supersedes(request.intent) }
		if let active = state.granted(where: superseded) {
			return schedule(recording: expired + [Event(request: active, phase: .coalesced, source: source)], in: &state)
		}
		if let index = state.pending.firstIndex(where: superseded) {
			let original = state.pending[index]
			let promoted = Request(id: original.id, intent: intent, source: original.source)
			state.pending[index] = promoted
			return schedule(recording: expired + [Event(request: promoted, phase: .escalated, source: source)], in: &state)
		}
		return enqueue(Request(id: id ?? uuid(), intent: intent, source: source), in: &state, recording: expired)
	}

	/// Remove the whole batch before admitting a successor. A mounted sheet still owns its slot until onDismiss.
	func withdraw(_ ids: [UUID], in state: inout State) -> Effect<Action> {
		guard !ids.isEmpty else { return .none }
		var events: [Event] = []
		for id in ids {
			if state.mountedModalID == id {
				state.modalDismissal = .withdrawal
			} else if let request = state.release(id) {
				events.append(Event(request: request, phase: .withdrawn))
			}
		}
		let withdrawn = Set(ids)
		state.pending.removeAll { request in
			guard withdrawn.contains(request.id) else { return false }
			events.append(Event(request: request, phase: .withdrawn))
			return true
		}
		return events.isEmpty ? .none : schedule(recording: events, in: &state)
	}

	func enqueue(_ request: Request, in state: inout State, recording earlier: [Event] = []) -> Effect<Action> {
		guard !state.events.contains(where: { $0.request.id == request.id }) else {
			return earlier.isEmpty ? .none : schedule(recording: earlier, in: &state)
		}
		state.pending.append(request)
		let deadline = clock.now.advanced(by: Self.pendingLifetime)
		state.deadlines[request.id] = deadline
		let admission = schedule(recording: earlier + [Event(request: request, phase: .requested)], in: &state)
		guard !state.isGranted(request.id) else { return admission }
		return .merge(admission, expiryEffect(for: request.id, deadline: deadline, queueID: state.queueID))
	}

	private func expiryEffect(for id: UUID, deadline: AnyClock<Duration>.Instant, queueID: UUID) -> Effect<Action> {
		.run { [clock] send in
			try await clock.sleep(until: deadline)
			await send(.expired(id))
		}
		.cancellable(id: ExpiryID(queueID: queueID, attemptID: id), cancelInFlight: true)
	}

	private func reconcilePresenters(in state: inout State) -> Effect<Action> {
		var deferred: [Request] = []
		var completed: [Event] = []
		if let modal = state.activeModal, !state.availablePresenterIDs.contains(modal.id),
		   state.mountedModalID != modal.id, state.modalDismissal == nil {
			_ = state.release(modal.id)
			deferred.append(modal)
		}
		for edge in [Placement.top, .bottom] {
			guard let toast = state.activeToasts[edge], !state.availablePresenterIDs.contains(toast.id) else { continue }
			if state.displayedToasts.contains(toast.id) {
				// The current visit still owns its presenters until a deferred page switch commits.
				guard state.visibility == .selected else { continue }
				completed.append(Event(request: toast, phase: .presenterRemoved))
			} else {
				deferred.append(toast)
			}
			_ = state.release(toast.id)
		}

		var effects: [Effect<Action>] = []
		if !deferred.isEmpty {
			// A declaration can disappear between grant and display. Restore original FIFO positions.
			let waiting = Dictionary(uniqueKeysWithValues: (state.pending + deferred).map { ($0.id, $0) })
			state.pending = state.events.compactMap { $0.phase == .requested ? waiting[$0.request.id] : nil }
			for request in deferred {
				if let deadline = state.deadlines[request.id], clock.now < deadline {
					effects.append(expiryEffect(for: request.id, deadline: deadline, queueID: state.queueID))
				}
			}
		}
		let changes = completed + deferred.map { Event(request: $0, phase: .deferred) }
		effects.append(schedule(recording: changes, in: &state))
		return .merge(effects)
	}

	private func schedule(after event: Event? = nil, in state: inout State) -> Effect<Action> {
		schedule(recording: event.map { [$0] } ?? [], in: &state)
	}

	private func takeExpired(in state: inout State) -> [Event] {
		// A mount can reach the reducer before an already-due timer action (e.g. after app suspension).
		let now = clock.now
		let expired = state.pending.filter { request in
			guard let deadline = state.deadlines[request.id] else { return false }
			return deadline <= now
		}
		let expiredIDs = Set(expired.map(\.id))
		if !expiredIDs.isEmpty { state.pending.removeAll { expiredIDs.contains($0.id) } }
		return expired.map { Event(request: $0, phase: .expired) }
	}

	private func schedule(recording initial: [Event], in state: inout State) -> Effect<Action> {
		let events = initial + takeExpired(in: &state) + state.admitPending()
		let queueID = state.queueID
		var effects: [Effect<Action>] = []
		for event in events {
			switch event.phase {
			case .finished, .timedOut, .presenterRemoved, .cancelled, .withdrawn, .expired:
				state.deadlines[event.request.id] = nil
				effects.append(.cancel(id: ExpiryID(queueID: queueID, attemptID: event.request.id)))
			case .granted:
				effects.append(.cancel(id: ExpiryID(queueID: queueID, attemptID: event.request.id)))
			default:
				break
			}
		}
		let ended = state.displayedToasts.filter { !state.isGranted($0) }
		for id in ended {
			state.displayedToasts.remove(id)
			effects.append(.cancel(id: DisplayID(queueID: queueID, attemptID: id)))
		}
		if !events.isEmpty { effects.append(record(events, in: &state)) }
		return .merge(effects)
	}

	private func removePending(_ id: UUID, phase: Event.Phase, in state: inout State) -> Effect<Action> {
		guard let index = state.pending.firstIndex(where: { $0.id == id }) else { return .none }
		let request = state.pending.remove(at: index)
		return schedule(after: Event(request: request, phase: phase), in: &state)
	}

	private func record(_ events: [Event], in state: inout State) -> Effect<Action> {
		state.events.append(contentsOf: events)
		return .run { [analytics] _ in
			for event in events { analytics.record(event) }
		}
	}
}

extension PresentationQueueFeature.Event.Phase {
	var lifecycle: QueuedPresentationLifecycle? {
		switch self {
		case .requested: .queued
		case .granted: .granted
		case .appeared: .appeared
		case .deferred: .deferred
		case .finished: .ended(.dismissed)
		case .timedOut: .ended(.timedOut)
		case .presenterRemoved: .ended(.presenterRemoved)
		case .withdrawn: .ended(.withdrawn)
		case .expired: .ended(.expired)
		case .cancelled: .ended(.interrupted)
		case .coalesced, .escalated, .presenterAttached, .interacted: nil
		}
	}
}
