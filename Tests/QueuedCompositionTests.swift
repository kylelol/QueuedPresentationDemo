import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

/// A second screen reuses Chat unchanged. Both rows can issue the same intent and response.
@Reducer
private struct ChatList {
	@ObservableState
	struct State: Equatable {
		var chats = IdentifiedArray(uniqueElements: [ChatFeature.State(), ChatFeature.State()], id: \.sessionID)
		var queue = StreamPresentationQueue.State()
	}

	enum Action {
		case chats(IdentifiedAction<UUID, ChatFeature.Action>)
		case queue(StreamPresentationQueue.Action)
		case seedUnread(UUID)
		case removeChat(UUID)
	}

	static var presentations: StreamPresentations<Self> {
		.forEach(\.chats, action: \.chats) { ChatFeature() }
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .seedUnread(id):
				let prompt = ChatFeature.UnreadPrompt(id: UUID(), count: 7)
				state.chats[id: id]?.unreadCount = prompt.count
				state.chats[id: id]?.$unreadPrompt.request(id: prompt.id, prompt)
			case let .removeChat(id):
				state.chats.remove(id: id)
			default: break
			}
			return .none
		}
		.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
	}
}

/// Uses the same row domain as ChatList with a different reducer implementation.
@Reducer
private struct ObservedConnection: QueuedPresentationProviding {
	typealias State = ChatFeature.State
	typealias Action = ChatFeature.Action

	static var presentations: StreamPresentations<Self> {
		.alert(\.$alert, action: \.alert, intent: .reconnectChat, response: \.chat)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .disconnected: state.connected = false
			case .alert(.presented(_, .retry)): state.retries += 1
			default: break
			}
			return .none
		}
		.onChange(of: \.connected) { _, state in
			if !state.connected {
				let alert = AlertState<ChatFeature.AlertAction> { TextState("Retry connection?") }
				state.$alert.request(id: alert.id, alert)
			}
			return .none
		}
	}
}

@MainActor
struct QueuedCompositionTests {
	@Test func resettingAnEditorEndsItsSheetEffectsEvenWhenItsOldStateIsRetained() async throws {
		let store = TestStore(initialState: StreamFeature.State()) {
			Reduce<StreamFeature.State, StreamFeature.Action> { state, action in
				if case let .removeEditor(id) = action, let owner = state.editors[id: id]?.owner {
					// Replace the row's state at the same path without sending an action to the row.
					state.editors[id: id] = EditorFeature.State(owner: owner)
				}
				return .none
			}
			.presentationQueue(\.queue, action: \.queue, presentations: StreamFeature.presentations)
		} withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		store.exhaustivity = .off
		let row = store.state.editors[0].id
		await store.send(.editors(.element(id: row, action: .editTapped)))
		let id = try #require(store.state.queue.pending.first?.id)
		await store.send(.queue(.presentersChanged([id])))
		await store.receive(\.editors[id: row].draft, .lifecycle(id: id, .granted))
		let sheetEffect = await store.send(.editors(.element(id: row, action: .draft(.presented(id: id, .textChanged("Old draft"))))))
		let snapshot = try #require(store.state.editors[id: row])
		defer { withExtendedLifetime(snapshot) {} }

		await store.send(.removeEditor(row))
		#expect(store.state.queue.activeModal == nil && store.state.editors[id: row]?.draft == nil)
		await sheetEffect.finish(timeout: .seconds(1))
	}

	@Test func standaloneProviderInstallsItsDeclaredLifecycleAroundItsBody() throws {
		let store = Store(initialState: ObservedConnection.State()) { ObservedConnection() }
		store.send(.disconnected)
		let id = try #require(store.$alert.entries.first?.id)
		store.send(.alert(.presented(id: id, .retry)))
		#expect(store.retries == 0)
		store.send(.alert(.lifecycle(id: id, .granted)))
		#expect(store.alert?.id == id)
		store.send(.alert(.presented(id: id, .retry)))
		#expect(store.retries == 1)
		store.send(.alert(.lifecycle(id: id, .ended(.dismissed))))
		#expect(store.$alert.entries.isEmpty)
	}

	@Test func standardReducerModifierCanRequestAnAlertFromAnIdentifiedChild() throws {
		let rows = StreamPresentations<ChatList>.forEach(\.chats, action: \.chats) { ObservedConnection() }
		let store = Store(initialState: ChatList.State()) {
			EmptyReducer()
				.presentationQueue(\.queue, action: \.queue, presentations: rows)
		} withDependencies: {
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		let row = store.chats.ids[1]
		store.send(.chats(.element(id: row, action: .disconnected)))
		let id = try #require(store.chats[id: row]?.$alert.entries.first?.id)
		#expect(store.queue.pending.map(\.id) == [id])
		#expect(store.chats[id: row]?.alert == nil)

		store.send(.queue(.presentersChanged([id])))
		#expect(store.chats[id: row]?.alert?.id == id)
		store.send(.queue(.modalPresenterMounted(id)))
		store.send(.queue(.alertButtonTapped(id, .chat(.retry))))
		#expect(store.chats.map(\.retries) == [0, 1])
		store.send(.queue(.finished(id)))
		#expect(store.chats[id: row]?.$alert.entries.isEmpty == true)
		#expect(store.queue.registrations.isEmpty)
	}

	@Test func identicalAlertResponsesGoBackToTheGrantingRow() throws {
		var initial = ChatList.State()
		let first = initial.chats.ids[0], second = initial.chats.ids[1]
		// Both rows start with a copy of the same empty wrapper.
		let shared = try #require(initial.chats[id: first]?.$unreadPrompt)
		initial.chats[id: second]?.$unreadPrompt = shared
		let store = Store(initialState: initial) { ChatList() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		store.send(.seedUnread(first))
		store.send(.chats(.element(id: second, action: .messagesReceived(3))))
		let firstRequest = try #require(store.chats[id: first]?.$unreadPrompt.entries.first?.id)
		let secondRequest = try #require(store.chats[id: second]?.$unreadPrompt.entries.first?.id)
		#expect(store.queue.pending.map(\.id) == [firstRequest, secondRequest])

		// Only the second row mounts. The first stays queued with its original position.
		store.send(.queue(.presentersChanged([secondRequest])))
		#expect(store.queue.activeModal?.id == secondRequest)
		store.send(.queue(.alertButtonTapped(secondRequest, .unreadPrompt(.markAllRead))))
		#expect(store.chats[id: second]?.unreadCount == 0)
		#expect(store.chats[id: first]?.unreadCount == 7)
		store.send(.queue(.presentersChanged([firstRequest])))
		#expect(store.chats[id: first]?.unreadPrompt?.id == firstRequest)
		store.send(.queue(.alertButtonTapped(secondRequest, .unreadPrompt(.markAllRead))))
		#expect(store.chats[id: first]?.unreadCount == 7)
		store.send(.queue(.finished(firstRequest)))
		#expect(store.queue.registrations.isEmpty)
	}

	@Test func discoversPreloadedRequestAndDropsReturnRouteWhenMountedOwnerIsRemoved() throws {
		var initial = ChatList.State()
		let row = initial.chats.ids[0], sibling = initial.chats.ids[1]
		let alert = AlertState<ChatFeature.AlertAction> { TextState("Reconnect?") }
		initial.chats[id: row]?.$alert.request(id: alert.id, alert)
		let store = Store(initialState: initial) { ChatList() } withDependencies: {
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		store.send(.queue(.presentersChanged([alert.id])))
		#expect(store.queue.activeModal?.id == alert.id && store.chats[id: row]?.alert?.id == alert.id)
		store.send(.queue(.modalPresenterMounted(alert.id)))
		store.send(.removeChat(row))
		#expect(store.queue.dismissingModalID == alert.id)
		store.send(.queue(.alertButtonTapped(alert.id, .chat(.retry))))
		store.send(.queue(.finished(alert.id)))
		#expect(store.queue.activeModal == nil && store.queue.registrations.isEmpty)
		#expect(store.chats[id: sibling]?.retries == 0)
	}
}
