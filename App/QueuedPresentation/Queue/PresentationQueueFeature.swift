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

	/// A request can win its slot more than once. Each turn has its own callback identity.
	struct InlineGrant: Equatable, Sendable {
		let id: UUID
		let request: Request
		var appeared = false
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
		// Distributed presenters register a stable location even when it has no requests.
		var mountedSlots: [Kind: Set<UUID>] = [:]
		var exiting: [UUID: QueuedPresentationLifecycle.EndReason] = [:]
		var coolingDown: [Kind: UUID] = [:]
		var responses: [UUID: Intent.Response] = [:]

		func canPresent(_ request: Request) -> Bool {
			availablePresenterIDs.contains(request.id) || mountedSlots[request.kind]?.isEmpty == false
		}

		// Keep each original deadline through mount changes and in-place priority promotions.
		var deadlines: [UUID: AnyClock<Duration>.Instant] = [:]
		var activeModal: Request?
		var mountedModalID: UUID?
		var modalDismissal: ModalDismissal?
		var dismissingModalID: UUID? { modalDismissal == nil ? nil : activeModal?.id }
		var displayedToasts: Set<UUID> = []
		var activeToasts: [Placement: Request] = [:]
		var inlineGrants: [String: InlineGrant] = [:]
		var activeInline: [String: Request] { inlineGrants.mapValues(\.request) }

		func inlineGrantID(for requestID: UUID) -> UUID? {
			inlineGrants.values.first { $0.request.id == requestID }?.id
		}

		var pending: [Request] = []
		// Requests submitted by ID receive one terminal delegate, including when a visit closes.
		fileprivate var completionIDs: Set<UUID> = []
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
			return activeToasts.values.first(where: matches) ?? inlineGrants.values.first { matches($0.request) }?.request
		}

		func grantedRequest(_ id: UUID) -> Request? {
			if let activeModal, activeModal.id == id { return activeModal }
			return activeToasts.values.first { $0.id == id } ?? inlineGrants.values.first { $0.request.id == id }?.request
		}

		func isGranted(_ id: UUID) -> Bool {
			grantedRequest(id) != nil
		}

		mutating func release(_ id: UUID) -> Request? {
			if let modal = activeModal, modal.id == id {
				activeModal = nil
				mountedModalID = nil
				modalDismissal = nil
				return modal
			}
			if let slot = inlineGrants.first(where: { $0.value.request.id == id })?.key {
				return inlineGrants.removeValue(forKey: slot)?.request
			}
			guard let edge = activeToasts.first(where: { $0.value.id == id })?.key else { return nil }
			return activeToasts.removeValue(forKey: edge)
		}

		/// Put deferred occurrences back at their original arrival positions. A new submission
		/// may already be pending while its requested event is still being recorded.
		fileprivate mutating func restorePending(_ deferred: [Request]) {
			guard !deferred.isEmpty else { return }
			var waiting = Dictionary(uniqueKeysWithValues: (pending + deferred).map { ($0.id, $0) })
			let original = events.compactMap { $0.phase == .requested ? waiting.removeValue(forKey: $0.request.id) : nil }
			pending = original + pending.filter { waiting[$0.id] != nil }
		}

		fileprivate mutating func deferInlineRequests() -> [Request] {
			guard !inlineGrants.isEmpty else { return [] }
			let urgentSlots = Set(pending.compactMap { request -> String? in
				guard visibility == .selected, request.priority == .high, canPresent(request),
					  case let .inline(slot) = request.kind else { return nil }
				return slot
			})
			// Sorting keeps lifecycle delivery deterministic when several presenters unmount together.
			return inlineGrants.keys.sorted().compactMap { slot in
				guard let request = inlineGrants[slot]?.request,
					  !canPresent(request) || (request.priority == .normal && urgentSlots.contains(slot))
				else { return nil }
				return inlineGrants.removeValue(forKey: slot)?.request
			}
		}

		fileprivate mutating func admitPending(makeGrantID: () -> UUID) -> [Event] {
			guard visibility == .selected, !pending.isEmpty else { return [] }
			var transitions: [Event] = []
			var canAdmitModalOrToast = activeModal == nil
			var grantedToast = false
			// Pending retains arrival order. Skip occupied toast positions within each priority.
			// The first pending modal takes precedence over candidates behind it.
			for priority in [Priority.high, .normal] {
				for request in pending where request.priority == priority && canPresent(request) && coolingDown[request.kind] == nil {
					switch request.kind {
					case let .inline(slot):
						guard inlineGrants[slot] == nil else { continue }
						inlineGrants[slot] = InlineGrant(id: makeGrantID(), request: request)
						transitions.append(Event(request: request, phase: .granted))
					case .sheet, .alert, .overlayAlert:
						guard canAdmitModalOrToast else { continue }
						// A toast admitted earlier in this pass gets a chance to display.
						if request.interruptsVisibleToasts && !grantedToast {
							for edge in Placement.allCases {
								if let toast = activeToasts.removeValue(forKey: edge) {
									transitions.append(Event(request: toast, phase: .cancelled))
								}
							}
						}
						if activeToasts.isEmpty {
							activeModal = request
							transitions.append(Event(request: request, phase: .granted))
						}
						canAdmitModalOrToast = false
					case let .toast(edge):
						if canAdmitModalOrToast && activeToasts[edge] == nil {
							grantedToast = true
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
		/// Distinct IDs get independent turns and terminal delegates. A replay within the visit is ignored.
		case submit(id: UUID, intent: Intent, source: PresentationSource)
		case withdraw(id: UUID)
		case delegate(Delegate)
		case resumeAdmissions, endVisit
		case presentersChanged(Set<UUID>)
		case slot(SlotEvent)
		case displayElapsed(Turn)
		case cooldownElapsed(Kind, UUID)
		case toastAppeared(UUID), toastTimedOut(UUID)
		case inlineAppeared(id: UUID, grantID: UUID, site: PresentationSource)
		case modalPresenterMounted(UUID), modalAppeared(UUID)
		case presenterAttached(UUID, at: PresentationSource)
		case dismissModal(UUID)
		case alertButtonTapped(UUID, Intent.Response)
		case finished(UUID)
		case expired(UUID)
	}

	enum Delegate: Equatable {
		case requestEnded(id: UUID, reason: QueuedPresentationLifecycle.EndReason, response: Intent.Response? = nil)
	}

	static var toastDuration: Duration { PresentationTiming.toastDuration }
	static var pendingLifetime: Duration { .seconds(60) }
	@Dependency(\.uuid) var uuid
	@Dependency(\.presentationClock) var clock
	@Dependency(QueueAnalytics<Intent>.self) var analytics

	struct DisplayID: Hashable {
		let queueID: UUID
		let attemptID: UUID
	}

	private struct ExpiryID: Hashable {
		let queueID: UUID
		let attemptID: UUID
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			guard state.visibility != .offscreen else {
				if case let .submit(id, _, _) = action {
					return .send(.delegate(.requestEnded(id: id, reason: .offscreen)))
				}
				return .none
			}
			switch action {
			case .endVisit:
				guard state.visibility == .awaitingDismissal, state.mountedModalID == nil else { return .none }
				let queueID = state.queueID
				let expiryTimers = state.deadlines.keys.map { Effect<Action>.cancel(id: ExpiryID(queueID: queueID, attemptID: $0)) }
				let visibleIDs = Array(state.displayedToasts) + [state.activeModal?.id].compactMap { $0 }
				let displayTimers = visibleIDs.map { Effect<Action>.cancel(id: DisplayID(queueID: queueID, attemptID: $0)) }
				let slotTimers = state.coolingDown.values.map { Effect<Action>.cancel(id: CooldownID(queueID: queueID, id: $0)) }
				let inlineTimers = state.inlineGrants.values.map { Effect<Action>.cancel(id: DisplayID(queueID: queueID, attemptID: $0.id)) }
				let completions = state.completionIDs.map { Effect<Action>.send(.delegate(.requestEnded(id: $0, reason: .offscreen))) }
				state = State(queueID: queueID, visibility: .offscreen)
				return .merge(expiryTimers + displayTimers + slotTimers + inlineTimers + completions)

			case let .slot(event):
				return handleSlot(event, in: &state)

			case let .displayElapsed(turn):
				guard state.currentTurn(turn.requestID) == turn else { return .none }
				return beginExit(turn, reason: .timedOut, in: &state)

			case let .cooldownElapsed(kind, id):
				guard state.coolingDown[kind] == id else { return .none }
				state.coolingDown[kind] = nil
				return schedule(in: &state)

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

			case let .submit(id, intent, source):
				return enqueue(Request(id: id, intent: intent, source: source), in: &state, reportEnd: true)

			case let .withdraw(id):
				return withdraw([id], in: &state)

			case .delegate:
				return .none

			case let .toastAppeared(id):
				guard let request = state.activeToasts.values.first(where: { $0.id == id }),
					  state.displayedToasts.insert(id).inserted else { return .none }
				let appearance = record([Event(request: request, phase: .appeared)], in: &state)
				let timer = displayTimer(for: request, turnID: id, queueID: state.queueID)
				return .merge(appearance, timer)

			case let .toastTimedOut(id):
				guard state.displayedToasts.contains(id), let turn = state.currentTurn(id) else { return .none }
				return beginExit(turn, reason: .timedOut, in: &state)

			case let .inlineAppeared(id, grantID, site):
				guard let (slot, grant) = state.inlineGrants.first(where: { $0.value.request.id == id }),
					  grant.id == grantID, !grant.appeared else { return .none }
				state.inlineGrants[slot]?.appeared = true
				let timer = displayTimer(for: grant.request, turnID: grantID, queueID: state.queueID)
				let appearance = record([Event(request: grant.request, phase: .presenterAttached, modifierSite: site),
										 Event(request: grant.request, phase: .appeared)], in: &state)
				return .merge(timer, appearance)

			case let .modalPresenterMounted(id):
				if state.activeModal?.id == id { state.mountedModalID = id }
				return .none

			case let .modalAppeared(id):
				guard let modal = state.activeModal, modal.id == id, state.modalDismissal == nil,
					  state.events.last(where: { $0.request.id == id && ($0.phase == .granted || $0.phase == .appeared) })?.phase == .granted
				else { return .none }
				let appearance = record([Event(request: modal, phase: .appeared)], in: &state)
				guard state.mountedSlots[modal.kind] != nil else { return appearance }
				let timer = displayTimer(for: modal, turnID: id, queueID: state.queueID)
				return .merge(appearance, timer)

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
				if !wasWithdrawn, state.exiting[id] != nil, let turn = state.currentTurn(id) {
					return finishExit(turn, in: &state)
				}
				guard let request = state.release(id) else { return .none }
				return schedule(after: Event(request: request, phase: wasWithdrawn ? .withdrawn : .finished), in: &state)

			case let .expired(id):
				guard state.deadlines[id] != nil else { return .none }
				return removePending(id, phase: .expired, in: &state)
			}
		}
	}

	func dismissModal(_ id: UUID, in state: inout State) -> Effect<Action> {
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

	func enqueue(_ request: Request, in state: inout State, recording earlier: [Event] = [], reportEnd: Bool = false) -> Effect<Action> {
		guard !state.events.contains(where: { $0.request.id == request.id }) else {
			return earlier.isEmpty ? .none : schedule(recording: earlier, in: &state)
		}
		if reportEnd { state.completionIDs.insert(request.id) }
		state.pending.append(request)
		let deadline = clock.now.advanced(by: Self.pendingLifetime)
		if request.intent.expiresWhilePending { state.deadlines[request.id] = deadline }
		let admission = schedule(recording: earlier + [Event(request: request, phase: .requested)], in: &state)
		guard request.intent.expiresWhilePending, !state.isGranted(request.id) else { return admission }
		return .merge(admission, expiryEffect(for: request.id, deadline: deadline, queueID: state.queueID))
	}

	private func expiryEffect(for id: UUID, deadline: AnyClock<Duration>.Instant, queueID: UUID) -> Effect<Action> {
		.run { [clock] send in
			try await clock.sleep(until: deadline)
			await send(.expired(id))
		}
		.cancellable(id: ExpiryID(queueID: queueID, attemptID: id), cancelInFlight: true)
	}

	func reconcilePresenters(in state: inout State) -> Effect<Action> {
		var deferred: [Request] = []
		var completed: [Event] = []
		if let modal = state.activeModal, !state.canPresent(modal),
		   state.mountedModalID != modal.id, state.modalDismissal == nil {
			_ = state.release(modal.id)
			deferred.append(modal)
		}
		for edge in Placement.allCases {
			guard let toast = state.activeToasts[edge], !state.canPresent(toast) else { continue }
			if state.displayedToasts.contains(toast.id) {
				// The current visit still owns its presenters until a deferred page switch commits.
				guard state.visibility == .selected else { continue }
				completed.append(Event(request: toast, phase: .presenterRemoved))
			} else {
				deferred.append(toast)
			}
			_ = state.release(toast.id)
		}

		state.restorePending(deferred)
		return schedule(recording: completed + deferred.map { Event(request: $0, phase: .deferred) }, in: &state)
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

	func schedule(recording initial: [Event], in state: inout State) -> Effect<Action> {
		var events = initial + takeExpired(in: &state)
		let previousInline = state.inlineGrants
		let deferred = state.deferInlineRequests()
		if !deferred.isEmpty {
			state.restorePending(deferred)
			events += deferred.map { Event(request: $0, phase: .deferred) }
			events += takeExpired(in: &state)
		}
		events += state.admitPending(makeGrantID: { uuid() })
		let queueID = state.queueID
		var effects: [Effect<Action>] = []
		for (slot, grant) in previousInline where state.inlineGrants[slot]?.id != grant.id && grant.request.intent.timing.duration != nil {
			effects.append(.cancel(id: DisplayID(queueID: queueID, attemptID: grant.id)))
		}
		for event in events {
			switch event.phase.lifecycle {
			case let .ended(reason):
				state.deadlines[event.request.id] = nil
				effects.append(.cancel(id: ExpiryID(queueID: queueID, attemptID: event.request.id)))
				if event.request.intent.timing.duration != nil {
					effects.append(.cancel(id: DisplayID(queueID: queueID, attemptID: event.request.id)))
				}
				state.exiting[event.request.id] = nil
				let response = state.responses.removeValue(forKey: event.request.id)
				if state.completionIDs.remove(event.request.id) != nil {
					effects.append(.send(.delegate(.requestEnded(id: event.request.id, reason: reason, response: response))))
				}
			case .deferred:
				if let deadline = state.deadlines[event.request.id], state.pending.contains(where: { $0.id == event.request.id }) {
					effects.append(expiryEffect(for: event.request.id, deadline: deadline, queueID: queueID))
				}
			case .granted:
				effects.append(.cancel(id: ExpiryID(queueID: queueID, attemptID: event.request.id)))
			default:
				break
			}
		}
		state.displayedToasts.formIntersection(state.activeToasts.values.map(\.id))
		if !events.isEmpty { effects.append(record(events, in: &state)) }
		return .merge(effects)
	}

	private func removePending(_ id: UUID, phase: Event.Phase, in state: inout State) -> Effect<Action> {
		guard let index = state.pending.firstIndex(where: { $0.id == id }) else { return .none }
		let request = state.pending.remove(at: index)
		return schedule(after: Event(request: request, phase: phase), in: &state)
	}

	func record(_ events: [Event], in state: inout State) -> Effect<Action> {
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
