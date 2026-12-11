import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct QueuedPresentationActionTests {
	@Test func ownerReceivesEachPhaseOnceAndCanInspectItsValueOnDismissal() throws {
		let clock = TestClock()
		let received = LockIsolated<[QueuedPresentationAction<Never>]>([])
		let terminalValues = LockIsolated<[String]>([])
		let store = Store(initialState: StreamFeature.State()) {
			Reduce<StreamFeature.State, StreamFeature.Action> { state, action in
				if let event = action[case: \.room.conversation.channel.toast] {
					received.withValue { $0.append(event) }
					if case .lifecycle(_, .ended) = event, let value = state.room.conversation.channel.toast {
						terminalValues.withValue { $0.append(value) }
					}
				}
				return .none
			}
			StreamFeature()
		} withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(clock)
		}
		store.send(.channel(.messagePinned))
		let id = try #require(store.queue.pending.first?.id)
		store.reportVisiblePresenters()
		store.send(.queue(.presentersChanged([])))
		store.reportVisiblePresenters()
		store.send(.queue(.toastAppeared(id)))
		store.send(.queue(.toastAppeared(id)))
		store.send(.queue(.finished(id)))
		store.send(.queue(.finished(id)))
		let phases: [QueuedPresentationLifecycle] = [.queued, .granted, .deferred, .granted, .appeared, .ended(.dismissed)]
		#expect(received.value == phases.map { .lifecycle(id: id, $0) })
		#expect(terminalValues.value == ["Message pinned to channel"])
		#expect(store.room.conversation.channel.toast == nil)
	}

	@Test func pendingExpiryAndVisibleTimeoutReachTheFeatureAsDifferentActions() async throws {
		let clock = TestClock()
		let store = TestStore(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(clock)
		}
		store.exhaustivity = .off
		await store.send(.channel(.messagePinned))
		let waiting = try #require(store.state.queue.pending.first?.id)
		await store.receive(\.room.conversation.channel.toast, .lifecycle(id: waiting, .queued))
		await clock.advance(by: StreamPresentationQueue.pendingLifetime)
		await store.receive(\.room.conversation.channel.toast, .lifecycle(id: waiting, .ended(.expired)))
		#expect(store.state.room.conversation.channel.$toast.entries.isEmpty)

		await store.send(.channel(.messagePinned))
		let visible = try #require(store.state.queue.pending.first?.id)
		await store.receive(\.room.conversation.channel.toast, .lifecycle(id: visible, .queued))
		await store.send(.queue(.presentersChanged([visible])))
		await store.receive(\.room.conversation.channel.toast, .lifecycle(id: visible, .granted))
		await store.send(.queue(.toastAppeared(visible)))
		await store.receive(\.room.conversation.channel.toast, .lifecycle(id: visible, .appeared))
		await clock.advance(by: StreamPresentationQueue.toastDuration)
		await store.receive(\.room.conversation.channel.toast, .lifecycle(id: visible, .ended(.timedOut)))
		#expect(store.state.room.conversation.channel.lastToastLifecycle == .ended(.timedOut))
		await store.finish()
	}

	@Test func callbacksGoToTheSpecificEditorAndOffscreenRequestsEndWithoutAppearing() async throws {
		let clock = TestClock()
		let store = TestStore(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
		}
		store.exhaustivity = .off
		let editor = store.state.editors[1].id
		await store.send(.editors(.element(id: editor, action: .editTapped)))
		let draft = try #require(store.state.editors[id: editor]?.$draft.entries.first?.id)
		#expect(store.state.editors[id: editor]?.draft == nil)
		await store.send(.queue(.presentersChanged([draft])))
		await store.receive(\.editors[id: editor].draft, .lifecycle(id: draft, .granted))
		#expect(store.state.editors[id: editor]?.draft?.id == draft)
		await store.send(.editors(.element(id: editor, action: .draft(.presented(id: draft, .saveTapped)))))
		await clock.advance(by: .milliseconds(100))
		await store.receive(\.editors[id: editor].saveCompleted, draft)
		let toast = try #require(store.state.editors[id: editor]?.$saveToast.entries.first?.id)
		await store.receive(\.editors[id: editor].saveToast, .lifecycle(id: toast, .queued))
		await store.send(.queue(.presentersChanged([toast])))
		await store.receive(\.editors[id: editor].saveToast, .lifecycle(id: toast, .granted))
		await store.send(.queue(.finished(toast)))
		await store.receive(\.editors[id: editor].saveToast, .lifecycle(id: toast, .ended(.dismissed)))
		await store.finish()

		var hidden = StreamFeature.State()
		hidden.queue.visibility = .offscreen
		let received = LockIsolated<[QueuedPresentationAction<Never>]>([])
		let offscreenID = UUID()
		let offscreen = Store(initialState: hidden) {
			Reduce<StreamFeature.State, StreamFeature.Action> { _, action in
				if let event = action[case: \.room.conversation.channel.chat.toast] {
					received.withValue { $0.append(event) }
				}
				return .none
			}
			StreamFeature()
		} withDependencies: { $0.uuid = .constant(offscreenID) }
		offscreen.send(.chat(.syncCompleted))
		#expect(received.value == [.lifecycle(id: offscreenID, .ended(.offscreen))])
		#expect(offscreen.queue.events.isEmpty && offscreen.room.conversation.channel.chat.$toast.entries.isEmpty)
	}

	@Test func interruptionWithdrawalAndPresenterLossHaveDistinctTerminalReasons() throws {
		let clock = TestClock()
		let store = Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(clock)
		}
		let channel = store.scope(state: \.room.conversation.channel, action: \.room.conversation.channel)
		channel.send(.messagePinned)
		store.send(.queue(.command(.withdraw(.messagePinned))))
		#expect(channel.lastToastLifecycle == .ended(.withdrawn) && channel.toast == nil)

		channel.send(.messagePinned)
		store.reportVisiblePresenters()
		let first = try #require(store.queue.activeToasts[.bottom]?.id)
		store.send(.queue(.toastAppeared(first)))
		store.send(.queue(.presentersChanged([])))
		#expect(channel.lastToastLifecycle == .ended(.presenterRemoved) && channel.toast == nil)

		channel.send(.messagePinned)
		store.reportVisiblePresenters()
		let second = try #require(store.queue.activeToasts[.bottom]?.id)
		store.send(.queue(.toastAppeared(second)))
		store.send(.player(.attentionRequired))
		store.reportVisiblePresenters()
		#expect(channel.lastToastLifecycle == .ended(.interrupted) && channel.toast == nil)
		store.send(.queue(.toastTimedOut(first)))
		store.send(.queue(.finished(second)))
		#expect(channel.lastToastLifecycle == .ended(.interrupted))
	}

	@Test(arguments: [QueuedPresentationLifecycle.deferred, .ended(.dismissed)])
	func losingTheGrantCancelsOnlyTheDestinationEffect(_ phase: QueuedPresentationLifecycle) async {
		let clock = TestClock()
		let id = UUID()
		let cancellations = LockIsolated(0)
		let store = TestStore(initialState: InteractionState()) {
			Reduce<InteractionState, InteractionAction> { state, action in
				if case let .request(value) = action { state.$toast.request(id: id, value) }
				return .none
			}
			.queuedPresentation(\.$toast, action: \.toast) {
				Reduce<String, String> { _, _ in
					.run { _ in
						do { try await clock.sleep(for: .seconds(30)) }
						catch is CancellationError { cancellations.withValue { $0 += 1 } }
					}
				}
			}
		}
		await store.send(.request("Working")) { $0.$toast.request(id: id, "Working") }
		await store.send(.toast(.lifecycle(id: id, .granted))) { $0.$toast.grant(id) }
		await store.send(.toast(.presented(id: id, "Start")))
		await store.send(.toast(.lifecycle(id: id, phase))) {
			if phase == .deferred { $0.$toast.deferGrant(id) }
			else { $0.$toast.remove(id) }
		}
		await store.finish()
		#expect(cancellations.value == 1)
	}

	@Test func reducerRoutesActionsOnlyForTheActiveIDAndCleansUpAfterTheOwner() throws {
		let store = Store(initialState: InteractionState()) {
			Reduce<InteractionState, InteractionAction> { state, action in
				switch action {
				case let .request(text): state.$toast.append(text)
				case let .toast(.presented(_, response)): state.responses.append(response)
				case .toast(.lifecycle(_, .ended(.dismissed))):
					if let value = state.toast { state.responses.append("Ending " + value) }
				case .toast: break
				}
				return .none
			}
			.queuedPresentation(\.$toast, action: \.toast)
		} withDependencies: { $0.uuid = .incrementing }
		store.send(.request("First"))
		let first = try #require(store.state.$toast.entries.first?.id)
		store.send(.toast(.presented(id: first, "too early")))
		store.send(.toast(.lifecycle(id: first, .granted)))
		store.send(.toast(.presented(id: first, "Undo")))
		store.send(.toast(.lifecycle(id: first, .ended(.dismissed))))
		store.send(.request("Next"))
		let next = try #require(store.state.$toast.entries.first?.id)
		store.send(.toast(.lifecycle(id: next, .granted)))
		store.send(.toast(.presented(id: first, "too late")))
		#expect(store.state.responses == ["Undo", "Ending First"])
		#expect(store.state.toast == "Next")
	}
}

@ObservableState
private struct InteractionState: Equatable {
	@ObservationStateIgnored @QueuedPresentation var toast: String?
	var responses: [String] = []
}

@CasePathable
private enum InteractionAction {
	case request(String)
	case toast(QueuedPresentationAction<String>)
}
