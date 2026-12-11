import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct ChatPresentationTests {
	@Test func reconnectAlertDefinesItsButtonsAndHandlesOnlyItsGrantedRetry() throws {
		let store = Store(initialState: ChatFeature.State()) { ChatFeature() }
		store.send(.disconnected)
		let first = try #require(store.$alert.entries.first?.id)
		store.send(.disconnected)
		#expect(store.$alert.entries.map(\.id) == [first])
		#expect(store.alert == nil)
		store.send(.alert(.presented(id: first, .retry)))
		#expect(!store.connected && store.retries == 0)

		store.send(.alert(.lifecycle(id: first, .granted)))
		let alert = try #require(store.alert)
		#expect(alert.id == first)
		#expect(alert.title == TextState("Reconnect chat?"))
		#expect(alert.buttons == [
			ButtonState(action: .retry) { TextState("Retry") },
			ButtonState(role: .cancel) { TextState("Later") }
		])
		store.send(.alert(.presented(id: first, .retry)))
		#expect(store.connected && store.retries == 1)
		store.send(.alert(.lifecycle(id: first, .ended(.dismissed))))
		#expect(store.alert == nil && store.$alert.entries.isEmpty)

		store.send(.disconnected)
		let second = try #require(store.$alert.entries.first?.id)
		#expect(second != first)
		store.send(.alert(.lifecycle(id: first, .ended(.dismissed))))
		store.send(.alert(.presented(id: first, .retry)))
		#expect(store.$alert.entries.map(\.id) == [second])
		#expect(!store.connected && store.retries == 1)
		store.send(.reconnected)
		#expect(store.alert == nil && store.$alert.entries.isEmpty)
	}

	@Test func reconnectCancelsAllAlertsWithoutGrantingThemAnotherTurn() throws {
		try withDependencies {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		} operation: {
			var state = StreamFeature.State()
			let alert = AlertState<ChatFeature.AlertAction> { TextState("Reconnect?") }
			state.room.conversation.channel.chat.$alert.append(alert)
			state.room.conversation.channel.chat.$alert.append(alert)
			let ids = state.room.conversation.channel.chat.$alert.entries.map(\.id)
			try #require(ids.count == 2)
			let store = Store(initialState: state) { StreamFeature() }
			store.send(.chat(.messagesReceived(3)))
			let overlayID = try #require(store.room.conversation.channel.chat.$unreadPrompt.entries.first?.id)
			store.reportVisiblePresenters()
			#expect(store.queue.activeModal?.id == ids[0])
			#expect(store.queue.pending.map(\.id) == [ids[1], overlayID])

			store.send(.chat(.reconnected))
			#expect(!store.room.conversation.channel.chat.$alert.hasRequest)
			#expect(Set(store.queue.events.filter { $0.phase == .withdrawn }.map(\.request.id)) == Set(ids))
			#expect(!store.queue.events.contains { $0.request.id == ids[1] && $0.phase == .granted })
			#expect(store.queue.activeModal?.id == overlayID && store.queue.pending.isEmpty)

			store.send(.queue(.finished(ids[0])))
			#expect(store.queue.activeModal?.id == overlayID)
			#expect(store.room.conversation.channel.chat.unreadPrompt?.count == 3)
		}
	}

	@Test func unreadOverlayTracksLatestCountAcrossWaitingAppearanceAndDeferral() throws {
		let store = Store(initialState: ChatFeature.State()) { ChatFeature() } withDependencies: {
			$0.uuid = .incrementing
		}
		store.send(.messagesReceived(3))
		let first = try #require(store.$unreadPrompt.entries.first?.id)
		store.send(.messagesReceived(2))
		#expect(store.$unreadPrompt.entries.map(\.id) == [first])
		#expect(store.unreadPrompt == nil && store.unreadCount == 5)
		store.send(.unreadPrompt(.presented(id: first, .markAllRead)))
		#expect(store.unreadCount == 5)

		store.send(.unreadPrompt(.lifecycle(id: first, .granted)))
		#expect(store.unreadPrompt == .init(id: first, count: 5))
		store.send(.messagesReceived(1))
		#expect(store.unreadPrompt == .init(id: first, count: 6))
		store.send(.unreadPrompt(.lifecycle(id: first, .deferred)))
		#expect(store.unreadPrompt == nil)
		store.send(.unreadPrompt(.lifecycle(id: first, .granted)))
		#expect(store.unreadPrompt == .init(id: first, count: 6))
		store.send(.unreadPrompt(.lifecycle(id: first, .ended(.dismissed))))
		#expect(store.unreadPrompt == nil && store.unreadCount == 6)

		store.send(.messagesReceived(1))
		let next = try #require(store.$unreadPrompt.entries.first?.id)
		store.send(.unreadPrompt(.lifecycle(id: next, .granted)))
		store.send(.unreadPrompt(.presented(id: first, .markAllRead)))
		#expect(store.unreadPrompt == .init(id: next, count: 7) && store.unreadCount == 7)
		store.send(.unreadPrompt(.presented(id: next, .markAllRead)))
		#expect(store.unreadCount == 0)
		store.send(.unreadPrompt(.lifecycle(id: next, .ended(.dismissed))))
		#expect(store.unreadPrompt == nil && store.$unreadPrompt.entries.isEmpty)
	}

	@Test func syncCallbackRequestsOneToastAndKeepsDestinationNilUntilGranted() throws {
		let store = Store(initialState: ChatFeature.State()) { ChatFeature() } withDependencies: {
			$0.uuid = .incrementing
		}
		store.send(.disconnected)
		let alertID = try #require(store.$alert.entries.first?.id)
		store.send(.syncCompleted)
		let toast = try #require(store.$toast.entries.first)
		#expect(store.toast == nil)
		#expect(toast.request.message == "Chat is up to date")
		store.send(.syncCompleted)
		#expect(store.syncCount == 2)
		#expect(store.$toast.entries.map(\.id) == [toast.id])
		store.send(.toast(.lifecycle(id: toast.id, .ended(.withdrawn))))
		#expect(store.$toast.entries.isEmpty && store.toast == nil)
		#expect(store.$alert.entries.map(\.id) == [alertID] && store.alert == nil)
	}
}
