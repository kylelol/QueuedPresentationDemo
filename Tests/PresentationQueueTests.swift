import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct PresentationQueueTests {
	typealias Queue = StreamPresentationQueue
	typealias Request = Queue.Request
	typealias Event = Queue.Event
	private static let fixtureGrantID = UUID()
	private typealias SchedulerStore = TestStore<Queue.State, SchedulerAction>

	@CasePathable enum SchedulerAction: Equatable {
		case requested(Request)
		case withdrawn(UUID)
		case queue(Queue.Action)
	}

	@Test func identicalIntentsCompleteIndependentlyByID() async {
		let clock = TestClock()
		let store = TestStore(initialState: Queue.State()) { Queue() } withDependencies: {
			$0.presentationClock = AnyClock(clock)
		}
		store.exhaustivity = .off
		let first = UUID(), second = UUID()
		let source = PresentationSource()
		await store.send(.submit(id: first, intent: .messagePinned, source: source))
		await store.send(.submit(id: second, intent: .messagePinned, source: source))
		await store.send(.submit(id: second, intent: .messagePinned, source: source))
		#expect(store.state.pending.map(\.id) == [first, second])

		await store.send(.withdraw(id: second))
		await store.receive(.delegate(.requestEnded(id: second, reason: .withdrawn)))
		#expect(store.state.pending.map(\.id) == [first])
		await clock.advance(by: Queue.pendingLifetime)
		await store.receive(.expired(first))
		await store.receive(.delegate(.requestEnded(id: first, reason: .expired)))
		store.exhaustivity = .on
		await store.send(.withdraw(id: second))
		await store.send(.finished(first))
		await store.finish()
	}

	@Test func endingAVisitCompletesAnOutstandingRequestAndDiscardsNewOffscreenRequests() async {
		let store = TestStore(initialState: Queue.State(visibility: .awaitingDismissal)) { Queue() } withDependencies: {
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		store.exhaustivity = .off
		let waiting = UUID(), late = UUID()
		await store.send(.submit(id: waiting, intent: .messagePinned, source: PresentationSource()))
		await store.send(.endVisit)
		await store.receive(.delegate(.requestEnded(id: waiting, reason: .offscreen)))
		store.exhaustivity = .on
		await store.send(.submit(id: late, intent: .messagePinned, source: PresentationSource()))
		await store.receive(.delegate(.requestEnded(id: late, reason: .offscreen)))
		await store.finish()
	}

	@Test func visibleSheetKeepsSlotThenPriorityAndFIFOChooseTheNextRequest() async {
		let sheet = Request(id: UUID(), kind: .sheet, priority: .normal)
		let normal = Request(id: UUID(), kind: .sheet, priority: .normal)
		let firstHigh = Request(id: UUID(), kind: .alert, priority: .high)
		let secondHigh = Request(id: UUID(), kind: .alert, priority: .high)
		let store = makeStore()

		await setPresenters(sheet, normal, firstHigh, secondHigh, in: store)
		await open(sheet, in: store)
		for waiting in [normal, firstHigh, secondHigh] { await enqueue(waiting, in: store) }
		await store.send(.requested(sheet))
		await store.send(.requested(firstHigh))
		await store.send(.queue(.finished(firstHigh.id)))

		await finish(sheet, granting: firstHigh, in: store)
		await store.send(.queue(.finished(sheet.id)))
		await store.send(.withdrawn(sheet.id))
		await store.send(.requested(sheet))
		await finish(firstHigh, granting: secondHigh, in: store)
		await finish(secondHigh, granting: normal, in: store)
		await finish(normal, in: store)
		await store.finish()
	}

	@Test func onlyMatchingPendingAttemptExpiresAtItsOwnDeadline() async {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		let sheet = Request(id: UUID(), kind: .sheet, priority: .normal)
		let stale = Request(id: UUID(), kind: .alert, priority: .high)
		let fresh = Request(id: UUID(), kind: .sheet, priority: .normal)

		await setPresenters(sheet, stale, fresh, in: store)
		await open(sheet, in: store)
		await enqueue(stale, in: store)
		await clock.advance(by: .seconds(20))
		await enqueue(fresh, in: store)
		await store.send(.queue(.expired(sheet.id)))
		await clock.advance(by: .seconds(40))
		await store.receive(.queue(.expired(stale.id))) {
			$0.deadlines[stale.id] = nil
			$0.pending = [fresh]
			$0.events.append(Event(request: stale, phase: .expired))
		}
		#expect(store.state.invalidatedIDs == [stale.id])
		await store.send(.queue(.expired(stale.id)))
		await store.send(.requested(stale))
		await finish(sheet, granting: fresh, in: store)
		await clock.advance(by: Queue.pendingLifetime)
		await finish(fresh, in: store)
		await store.finish()
	}

	@Test func removingWaitingAndGrantedOwnersReleasesOnlyTheirAttempts() async {
		let store = makeStore()
		let first = Request(id: UUID(), kind: .sheet, priority: .normal)
		let removed = Request(id: UUID(), kind: .alert, priority: .high)
		let next = Request(id: UUID(), kind: .alert, priority: .high)
		await setPresenters(first, removed, next, in: store)
		await open(first, in: store)
		await enqueue(removed, in: store)
		await enqueue(next, in: store)

		await store.send(.withdrawn(removed.id)) {
			$0.deadlines[removed.id] = nil
			$0.pending = [next]
			$0.events.append(Event(request: removed, phase: .withdrawn))
		}
		await store.send(.withdrawn(first.id)) {
			$0.deadlines[first.id] = nil
			$0.activeModal = next
			$0.pending = []
			$0.events += [Event(request: first, phase: .withdrawn), Event(request: next, phase: .granted)]
		}
		await store.send(.queue(.finished(first.id)))
		await store.send(.requested(removed))
		await store.send(.withdrawn(removed.id))
		await finish(next, in: store)
		await store.finish()
	}

	@Test func retryIsTrackedOnceForTheGrantedAlertAndAnActionlessDismissalRecordsNone() async {
		let recorded = LockIsolated<[Event]>([])
		let store = makeStore { event in recorded.withValue { $0.append(event) } }
		let alert = Request(id: UUID(), kind: .alert, priority: .high)
		let later = Request(id: UUID(), kind: .alert, priority: .high)
		await setPresenters(alert, later, in: store)
		await open(alert, in: store)
		await store.send(.queue(.modalPresenterMounted(alert.id))) { $0.mountedModalID = alert.id }
		await enqueue(later, in: store)
		await store.send(.queue(.alertButtonTapped(later.id, .chat(.retry))))
		await store.send(.queue(.alertButtonTapped(alert.id, .chat(.retry)))) {
			$0.events.append(Event(request: alert, phase: .interacted, response: .chat(.retry)))
			$0.modalDismissal = .native
		}
		await store.send(.queue(.alertButtonTapped(alert.id, .chat(.retry))))
		await finish(alert, granting: later, in: store)
		await store.send(.queue(.alertButtonTapped(alert.id, .chat(.retry))))
		await finish(later, in: store)
		await store.finish()

		#expect(store.state.interactionCount == 1)
		#expect(recorded.value.filter { $0.phase == .interacted } == [Event(request: alert, phase: .interacted, response: .chat(.retry))])
		#expect(recorded.value.count == store.state.events.count)
	}

	@Test func identicalAttemptIDsInSeparateStreamsDoNotShareGrantsOrTimerCancellation() async {
		let clock = TestClock()
		let left = makeStore(clock: clock)
		let right = makeStore(clock: clock)
		let sheet = Request(id: UUID(), kind: .sheet, priority: .normal)
		let alert = Request(id: UUID(), kind: .alert, priority: .high)

		for stream in [left, right] {
			await setPresenters(sheet, alert, in: stream)
			await open(sheet, in: stream)
			await enqueue(alert, in: stream)
		}
		await finish(sheet, granting: alert, in: left)
		#expect(right.state.activeModal == sheet)
		await clock.advance(by: Queue.pendingLifetime)
		await right.receive(.queue(.expired(alert.id))) {
			$0.deadlines[alert.id] = nil
			$0.pending = []
			$0.events.append(Event(request: alert, phase: .expired))
		}
		#expect(left.state.invalidatedIDs.isEmpty)
		await finish(alert, in: left)
		await finish(sheet, in: right)
		await left.finish()
		await right.finish()
	}

	@Test func busyTopEdgeDoesNotBlockBottomAndTopSuccessorsRemainFIFO() async {
		let store = makeStore()
		let top = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let first = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let second = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let bottom = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		await setPresenters(top, first, second, bottom, in: store)
		await open(top, in: store)
		await enqueue(first, in: store)
		await enqueue(second, in: store)
		await open(bottom, in: store)
		#expect(store.state.isGranted(top.id) && store.state.isGranted(bottom.id))
		#expect(!store.state.isGranted(first.id))

		await store.send(.withdrawn(top.id)) {
			$0.deadlines[top.id] = nil
			$0.activeToasts[.top] = first
			$0.pending = [second]
			$0.events += [Event(request: top, phase: .withdrawn), Event(request: first, phase: .granted)]
		}
		await store.send(.queue(.finished(top.id)))
		await store.send(.queue(.expired(first.id)))
		await store.send(.requested(top))
		await finish(first, granting: second, in: store)
		await finish(bottom, in: store)
		#expect(store.state.activeToasts == [.top: second])
		await finish(second, in: store)
		await store.finish()
	}

	@Test func modalWaitsForAllToastPositionsAndBlocksLaterEqualPriorityToasts() async {
		let store = makeStore()
		let top = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let center = Request(id: UUID(), kind: .toast(.center), priority: .normal)
		let bottom = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		let modal = Request(id: UUID(), kind: .alert, priority: .high)
		let nextTop = Request(id: UUID(), kind: .toast(.top), priority: .high)
		let nextBottom = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		await setPresenters(top, center, bottom, modal, nextTop, nextBottom, in: store)
		await open(top, in: store)
		await open(center, in: store)
		await open(bottom, in: store)
		await enqueue(modal, in: store)
		await enqueue(nextTop, in: store)
		await enqueue(nextBottom, in: store)

		await finish(top, in: store)
		await finish(bottom, in: store)
		#expect(store.state.activeToasts == [.center: center])
		await finish(center, granting: modal, in: store)
		await finish(modal, granting: nextTop, nextBottom, in: store)
		await finish(nextTop, in: store)
		await finish(nextBottom, in: store)
		await store.finish()
	}

	@Test func onlyHigherPriorityToastCanPassAWaitingModal() async {
		let store = makeStore()
		let top = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let modal = Request(id: UUID(), kind: .sheet, priority: .normal)
		let normal = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		let high = Request(id: UUID(), kind: .toast(.bottom), priority: .high)
		await setPresenters(top, modal, normal, high, in: store)
		await open(top, in: store)
		await enqueue(modal, in: store)
		await enqueue(normal, in: store)
		await open(high, in: store)
		await finish(high, in: store)
		await finish(top, granting: modal, in: store)
		await finish(modal, granting: normal, in: store)
		await finish(normal, in: store)
		await store.finish()
	}

	@Test(arguments: [true, false])
	func removingPendingModalImmediatelyAdmitsTheFreeEdge(expire: Bool) async {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		let top = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let modal = Request(id: UUID(), kind: .sheet, priority: .high)
		let bottom = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		await setPresenters(top, modal, bottom, in: store)
		await open(top, in: store)
		await enqueue(modal, in: store)
		await clock.advance(by: .seconds(10))
		await enqueue(bottom, in: store)

		let assertState: (inout Queue.State) -> Void = {
			$0.deadlines[modal.id] = nil
			$0.pending = []
			$0.activeToasts[.bottom] = bottom
			$0.events += [
				Event(request: modal, phase: expire ? .expired : .withdrawn),
				Event(request: bottom, phase: .granted)
			]
		}
		if expire {
			await clock.advance(by: .seconds(50))
			await store.receive(.queue(.expired(modal.id)), assert: assertState)
		} else {
			await store.send(.withdrawn(modal.id), assert: assertState)
		}
		await store.send(.withdrawn(modal.id))
		await store.send(.queue(.finished(modal.id)))
		await clock.advance(by: Queue.pendingLifetime)
		await finish(top, in: store)
		await finish(bottom, in: store)
		await store.finish()
	}

	@Test func interruptingSheetCancelsVisibleToastsAndRetainsTheWaitingRequests() async {
		let store = makeStore()
		let top = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let center = Request(id: UUID(), kind: .toast(.center), priority: .normal)
		let bottom = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		let nextTop = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let alert = Request(id: UUID(), kind: .alert, priority: .normal)
		let sheet = Request(id: UUID(), kind: .sheet, priority: .high, interruptsVisibleToasts: true)
		await setPresenters(bottom, top, center, nextTop, alert, sheet, in: store)
		await open(bottom, in: store)
		await open(center, in: store)
		await open(top, in: store)
		await enqueue(nextTop, in: store)
		await enqueue(alert, in: store)

		let deadline = store.dependencies.presentationClock.now.advanced(by: Queue.pendingLifetime)
		await store.send(.requested(sheet)) {
			$0.deadlines[sheet.id] = deadline
			$0.deadlines[top.id] = nil
			$0.deadlines[center.id] = nil
			$0.deadlines[bottom.id] = nil
			$0.activeToasts = [:]
			$0.activeModal = sheet
			$0.events += [
				Event(request: sheet, phase: .requested),
				Event(request: top, phase: .cancelled),
				Event(request: center, phase: .cancelled),
				Event(request: bottom, phase: .cancelled),
				Event(request: sheet, phase: .granted)
			]
		}
		#expect(store.state.invalidatedIDs == [top.id, center.id, bottom.id])
		await store.send(.requested(sheet))
		await store.send(.requested(top))
		await store.send(.withdrawn(bottom.id))
		await store.send(.queue(.finished(top.id)))
		await store.send(.queue(.expired(bottom.id)))

		await finish(sheet, granting: nextTop, in: store)
		await store.send(.requested(bottom))
		await store.send(.queue(.expired(top.id)))
		await store.send(.queue(.finished(bottom.id)))
		await store.send(.withdrawn(top.id))
		await finish(nextTop, granting: alert, in: store)
		await finish(alert, in: store)
		await store.finish()
	}

	@Test func dismissingAnUnshownNativeGrantDoesNotWaitForANativeCallback() async {
		let store = makeStore()
		let sheet = Request(id: UUID(), kind: .sheet, priority: .normal)
		let next = Request(id: UUID(), kind: .alert, priority: .high)
		await setPresenters(sheet, next, in: store)
		await open(sheet, in: store)
		await enqueue(next, in: store)

		await store.send(.queue(.dismissModal(sheet.id))) {
			$0.deadlines[sheet.id] = nil
			$0.activeModal = next
			$0.pending = []
			$0.events += [Event(request: sheet, phase: .finished), Event(request: next, phase: .granted)]
		}
		await setPresenters(next, in: store)
		await store.send(.queue(.finished(sheet.id)))
		await finish(next, in: store)
		await store.finish()
	}

	@Test(arguments: [Queue.Kind.sheet, .alert])
	func interruptingSheetWaitsBehindActiveModalsAndOlderEqualPriorityRequests(activeKind: Queue.Kind) async {
		let store = makeStore()
		let visible = Request(id: UUID(), kind: activeKind, priority: .normal)
		let first = Request(id: UUID(), kind: .alert, priority: .high)
		let second = Request(id: UUID(), kind: .sheet, priority: .high, interruptsVisibleToasts: true)
		await setPresenters(visible, first, second, in: store)
		await open(visible, in: store)
		await enqueue(first, in: store)
		await enqueue(second, in: store)
		await finish(visible, granting: first, in: store)
		await finish(first, granting: second, in: store)
		await finish(second, in: store)
		await store.finish()
	}

	@Test func interruptingSheetDoesNotCancelTheToastJustGrantedAheadOfIt() async {
		let store = makeStore()
		let modal = Request(id: UUID(), kind: .sheet, priority: .normal)
		let toast = Request(id: UUID(), kind: .toast(.bottom), priority: .high)
		let sheet = Request(id: UUID(), kind: .sheet, priority: .high, interruptsVisibleToasts: true)
		await setPresenters(modal, toast, sheet, in: store)
		await open(modal, in: store)
		await enqueue(toast, in: store)
		await enqueue(sheet, in: store)
		await finish(modal, granting: toast, in: store)
		#expect(store.state.invalidatedIDs.isEmpty)
		await finish(toast, granting: sheet, in: store)
		await finish(sheet, in: store)
		await store.finish()
	}

	@Test(arguments: [false, true])
	func urgencyPreservesOriginalOrderIncludingInPlacePromotion(promoteB: Bool) async throws {
		let clock = TestClock<Duration>()
		let queue = Store(initialState: Queue.State()) { Queue() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(clock)
		}
		func editor(_ name: String) -> StreamPresentationIntent { .edit(.init(id: UUID(), name: name)) }
		let blocker = editor("Blocker"), a = editor("A"), c = editor("C")
		let b: StreamPresentationIntent = promoteB ? .playerDetails : editor("B")
		queue.send(.command(.request(blocker)))
		let visible = try #require(queue.pending.first)
		queue.send(.presentersChanged([visible.id]))
		#expect(queue.activeModal?.id == visible.id)
		queue.send(.command(.submit([a, b, c, .reconnectChat])))
		let originalB = try #require(queue.pending.first { $0.intent == b })
		let deadline = try #require(queue.deadlines[originalB.id])
		await clock.advance(by: .seconds(1))
		queue.send(.command(.request(.playerNeedsAttention)))
		if promoteB {
			#expect(queue.deadlines[originalB.id] == deadline)
			#expect(queue.pending[1].id == originalB.id && queue.pending[1].intent == .playerNeedsAttention)
		}
		let expected: [StreamPresentationIntent] = promoteB
			? [.playerNeedsAttention, .reconnectChat, a, c]
			: [.reconnectChat, .playerNeedsAttention, a, b, c]
		queue.send(.presentersChanged(Set(queue.pending.map(\.id)).union([visible.id])))
		queue.send(.finished(visible.id))
		for intent in expected {
			let grant = try #require(queue.activeModal)
			#expect(grant.intent == intent)
			queue.send(.finished(grant.id))
		}
		#expect(queue.activeModal == nil && queue.pending.isEmpty)
	}

	@Test func latePresenterCompetesByPriorityAndOriginalArrival() async {
		let store = makeStore()
		let blocker = Request(id: UUID(), kind: .sheet, priority: .normal)
		let normal = Request(id: UUID(), kind: .sheet, priority: .normal)
		let firstHigh = Request(id: UUID(), kind: .alert, priority: .high)
		let secondHigh = Request(id: UUID(), kind: .alert, priority: .high)
		let thirdHigh = Request(id: UUID(), kind: .alert, priority: .high)
		await setPresenters(blocker, normal, secondHigh, thirdHigh, in: store)
		await open(blocker, in: store)
		for request in [normal, firstHigh, secondHigh, thirdHigh] { await enqueue(request, in: store) }
		await finish(blocker, granting: secondHigh, in: store)
		#expect(store.state.pending == [normal, firstHigh, thirdHigh])

		await setPresenters(normal, firstHigh, secondHigh, thirdHigh, in: store)
		await finish(secondHigh, granting: firstHigh, in: store)
		await finish(firstHigh, granting: thirdHigh, in: store)
		await finish(thirdHigh, granting: normal, in: store)
		await finish(normal, in: store)
		await store.finish()
	}

	@Test func unavailableUrgentSheetAllowsBothToastsUntilItsPresenterAppears() async {
		let store = makeStore()
		let top = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let bottom = Request(id: UUID(), kind: .toast(.bottom), priority: .normal)
		let urgent = Request(id: UUID(), kind: .sheet, priority: .high, interruptsVisibleToasts: true)
		await setPresenters(top, bottom, in: store)
		await open(top, in: store)
		await enqueue(urgent, in: store)
		await open(bottom, in: store)
		#expect(store.state.pending == [urgent])
		#expect(store.state.invalidatedIDs.isEmpty)

		let ready: Set<UUID> = [top.id, bottom.id, urgent.id]
		await store.send(.queue(.presentersChanged(ready))) {
			$0.deadlines[top.id] = nil
			$0.deadlines[bottom.id] = nil
			$0.availablePresenterIDs = ready
			$0.pending = []
			$0.activeToasts = [:]
			$0.activeModal = urgent
			$0.events += [
				Event(request: top, phase: .cancelled),
				Event(request: bottom, phase: .cancelled),
				Event(request: urgent, phase: .granted)
			]
		}
		await finish(urgent, in: store)
		await store.finish()
	}

	@Test func readinessChangesDoNotRenewExpiryOrReviveAnExpiredRequest() async {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		let visible = Request(id: UUID(), kind: .sheet, priority: .normal)
		let waiting = Request(id: UUID(), kind: .alert, priority: .high)
		await setPresenters(visible, in: store)
		await open(visible, in: store)
		await enqueue(waiting, in: store)
		await clock.advance(by: .seconds(30))
		await setPresenters(visible, waiting, in: store)
		await clock.advance(by: .seconds(29))
		await setPresenters(visible, in: store)
		#expect(store.state.pending == [waiting])

		await clock.advance(by: .seconds(1))
		await store.receive(.queue(.expired(waiting.id))) {
			$0.deadlines[waiting.id] = nil
			$0.pending = []
			$0.events.append(Event(request: waiting, phase: .expired))
		}
		await finish(visible, in: store)
		await setPresenters(waiting, in: store)
		await store.send(.requested(waiting))
		#expect(store.state.activeModal == nil && store.state.pending.isEmpty)
		#expect(store.state.invalidatedIDs == [waiting.id])
		await store.finish()
	}

	@Test func presenterArrivingAtTheDeadlineBeforeTimerDeliveryCannotWinTheSlot() async {
		let clock = TestClock()
		let queueClock = AnyClock(clock)
		let late = Request(id: UUID(), kind: .sheet, priority: .high, interruptsVisibleToasts: true)
		// Model a suspended app that receives the host update before its timer callback.
		var state = Queue.State()
		state.pending = [late]
		state.events = [Event(request: late, phase: .requested)]
		state.deadlines[late.id] = queueClock.now.advanced(by: Queue.pendingLifetime)
		await clock.advance(by: Queue.pendingLifetime)
		let store = TestStore(initialState: state) { Queue() } withDependencies: {
			$0.presentationClock = queueClock
		}

		await store.send(.presentersChanged([late.id])) {
			$0.availablePresenterIDs = [late.id]
			$0.pending = []
			$0.deadlines[late.id] = nil
			$0.events.append(Event(request: late, phase: .expired))
		}
		await store.send(.expired(late.id))
		#expect(store.state.activeModal == nil && store.state.invalidatedIDs == [late.id])
		await store.finish()
	}

	@Test func aFreshSubmissionAfterTheDeadlineDoesNotCoalesceWithTheExpiredAttempt() async throws {
		let clock = TestClock()
		let queueClock = AnyClock(clock)
		let stale = Request(id: UUID(), kind: .sheet, priority: .normal)
		var state = Queue.State()
		state.pending = [stale]
		state.events = [Event(request: stale, phase: .requested)]
		state.deadlines[stale.id] = queueClock.now.advanced(by: Queue.pendingLifetime)
		await clock.advance(by: Queue.pendingLifetime)
		let queue = Store(initialState: state) { Queue() } withDependencies: {
			$0.presentationClock = queueClock
			$0.uuid = .incrementing
		}
		queue.send(.command(.request(stale.intent)))
		let fresh = try #require(queue.pending.first)
		#expect(fresh.id != stale.id && queue.invalidatedIDs == [stale.id])
		queue.send(.expired(stale.id))
		queue.send(.presentersChanged([stale.id, fresh.id]))
		#expect(queue.activeModal == fresh && queue.pending.isEmpty)
	}

	@Test func losingAnUnshownGrantRestoresItsOriginalPlaceAndDeadline() async {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		let first = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let second = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		let third = Request(id: UUID(), kind: .toast(.top), priority: .normal)
		await setPresenters(first, second, third, in: store)
		await open(first, in: store)
		let originalDeadline = store.state.deadlines[first.id]
		await enqueue(second, in: store)
		await enqueue(third, in: store)
		await clock.advance(by: .seconds(40))

		let remaining: Set<UUID> = [second.id, third.id]
		await store.send(.queue(.presentersChanged(remaining))) {
			$0.availablePresenterIDs = remaining
			$0.activeToasts[.top] = second
			$0.pending = [first, third]
			$0.events += [Event(request: first, phase: .deferred), Event(request: second, phase: .granted)]
		}
		#expect(store.state.deadlines[first.id] == originalDeadline)
		await setPresenters(first, second, third, in: store)
		await finish(second, granting: first, in: store)
		await finish(first, granting: third, in: store)
		await finish(third, in: store)
		await store.finish()
	}

	@Test(arguments: [Queue.Kind.sheet, .alert])
	func mountedNativeModalRetainsItsSlotWhenItsDeclarationDisappears(kind: Queue.Kind) async {
		let store = makeStore()
		let native = Request(id: UUID(), kind: kind, priority: .normal)
		let next = Request(id: UUID(), kind: .sheet, priority: .high, interruptsVisibleToasts: true)
		await setPresenters(native, next, in: store)
		await open(native, in: store)
		await store.send(.queue(.modalPresenterMounted(native.id))) { $0.mountedModalID = native.id }
		await enqueue(next, in: store)
		await setPresenters(next, in: store)
		#expect(store.state.activeModal == native && store.state.mountedModalID == native.id)
		await store.send(.withdrawn(native.id)) { $0.modalDismissal = .withdrawal }
		await store.send(.queue(.finished(native.id))) {
			$0.deadlines[native.id] = nil
			$0.activeModal = next
			$0.mountedModalID = nil
			$0.modalDismissal = nil
			$0.pending = []
			$0.events += [Event(request: native, phase: .withdrawn), Event(request: next, phase: .granted)]
		}
		await finish(next, in: store)
		await store.finish()
	}

	private func setPresenters(_ requests: Request..., in store: SchedulerStore) async {
		let ids = Set(requests.map(\.id))
		await store.send(.queue(.presentersChanged(ids))) { $0.availablePresenterIDs = ids }
	}

	private func makeStore(
		clock: TestClock<Duration> = TestClock(),
		record: @escaping @Sendable (Event) -> Void = { _ in }
	) -> SchedulerStore {
		TestStore(initialState: Queue.State()) {
			CombineReducers {
				Scope(state: \Queue.State.self, action: \SchedulerAction.Cases.queue) { Queue() }
				// Inject already-classified requests to exercise arbitrary priorities and stable IDs.
				Reduce<Queue.State, SchedulerAction> { state, action in
					let scheduler = Queue()
					let effect: Effect<Queue.Action>
					switch action {
					case let .requested(request): effect = scheduler.enqueue(request, in: &state)
					case let .withdrawn(id): effect = scheduler.withdraw([id], in: &state)
					case .queue: return .none
					}
					return effect.map(SchedulerAction.queue)
				}
			}
		} withDependencies: {
			$0.presentationClock = AnyClock(clock)
			$0[QueueAnalytics<StreamPresentationIntent>.self] = .init(record: record)
			$0.uuid = .constant(Self.fixtureGrantID)
		}
	}

	private func open(_ request: Request, in store: SchedulerStore) async {
		let deadline = store.dependencies.presentationClock.now.advanced(by: Queue.pendingLifetime)
		await store.send(.requested(request)) {
			$0.deadlines[request.id] = deadline
			switch request.kind {
			case .alert, .overlayAlert, .sheet: $0.activeModal = request
			case let .toast(edge): $0.activeToasts[edge] = request
			case let .inline(slot): $0.$inlineGrants.withLock { $0[slot] = .init(id: Self.fixtureGrantID, request: request) }
			}
			$0.events += [Event(request: request, phase: .requested), Event(request: request, phase: .granted)]
		}
	}

	private func enqueue(_ request: Request, in store: SchedulerStore) async {
		let deadline = store.dependencies.presentationClock.now.advanced(by: Queue.pendingLifetime)
		await store.send(.requested(request)) {
			$0.deadlines[request.id] = deadline
			$0.pending.append(request)
			$0.events.append(Event(request: request, phase: .requested))
		}
	}

	private func finish(_ request: Request, granting next: Request..., in store: SchedulerStore) async {
		await store.send(.queue(.finished(request.id))) {
			$0.deadlines[request.id] = nil
			switch request.kind {
			case .alert, .overlayAlert, .sheet:
				$0.mountedModalID = nil
				$0.activeModal = nil
				$0.modalDismissal = nil
			case let .toast(edge): $0.activeToasts[edge] = nil
			case let .inline(slot): $0.$inlineGrants.withLock { $0[slot] = nil }
			}
			$0.events.append(Event(request: request, phase: .finished))
			for grant in next {
				$0.pending.removeAll { $0.id == grant.id }
				switch grant.kind {
				case .alert, .overlayAlert, .sheet: $0.activeModal = grant
				case let .toast(edge): $0.activeToasts[edge] = grant
				case let .inline(slot): $0.$inlineGrants.withLock { $0[slot] = .init(id: Self.fixtureGrantID, request: grant) }
				}
				$0.events.append(Event(request: grant, phase: .granted))
			}
		}
	}
}

// Synthetic combinations exercise the scheduler independently of the demo's policy table.
private extension StreamPresentationQueue.Request {
	init(id: UUID, kind: StreamPresentationQueue.Kind, priority: StreamPresentationQueue.Priority,
		 interruptsVisibleToasts: Bool = false) {
		let intent: StreamPresentationIntent = switch kind {
		case .sheet: .playerDetails
		case .alert: .reconnectChat
		case .overlayAlert: .reviewUnreadMessages
		case .toast(.top): .chatSynced
		case .toast(.center): .exampleToast(.init(placement: .center, number: 1))
		case .toast(.bottom): .messagePinned
		case let .inline(slot): .activity(slot)
		}
		self.init(id: id, intent: intent, kind: kind, priority: priority,
				  interruptsVisibleToasts: interruptsVisibleToasts, source: PresentationSource())
	}
}
