import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct ChatPresentationTests {
	@Test func reconnectAlertDefinesItsButtonsAndHandlesRetryLocally() throws {
		let store = Store(initialState: ChatFeature.State()) { ChatFeature() }
		store.send(.disconnected)
		let alert = try #require(store.alert)
		#expect(alert.title == TextState("Reconnect chat?"))
		#expect(alert.buttons == [
			ButtonState(action: .retry) { TextState("Retry") },
			ButtonState(role: .cancel) { TextState("Later") }
		])
		store.send(.disconnected)
		#expect(store.alert?.id == alert.id)
		store.send(.alert(.presented(.retry)))
		#expect(store.alert == nil)
		#expect(store.connected)
		#expect(store.retries == 1)

		store.send(.disconnected)
		let second = try #require(store.alert)
		store.send(.presentationEnded(alert.id))
		#expect(store.alert?.id == second.id)
		store.send(.reconnected)
		#expect(store.alert == nil)
		#expect(store.retries == 1)
	}

	@Test func unreadOverlayRetainsIdentityAndRoutesItsActionToChat() throws {
		let store = Store(initialState: ChatFeature.State()) {
			ChatFeature()
		} withDependencies: {
			$0.uuid = .incrementing
		}
		store.send(.messagesReceived(3))
		let prompt = try #require(store.unreadPrompt)
		store.send(.messagesReceived(2))
		#expect(store.unreadPrompt?.id == prompt.id)
		#expect(store.unreadPrompt?.count == 5)

		store.send(.presentationEnded(prompt.id))
		#expect(store.unreadPrompt == nil)
		#expect(store.unreadCount == 5)
		store.send(.messagesReceived(1))
		let next = try #require(store.unreadPrompt)
		#expect(next.id != prompt.id)
		#expect(next.count == 6)
		store.send(.unreadPrompt(.presented(.markAllRead)))
		#expect(store.unreadPrompt == nil)
		#expect(store.unreadCount == 0)
	}

	@Test func syncCallbackSetsAToastAndTerminalCleanupTargetsOnlyThatDestination() throws {
		let store = Store(initialState: ChatFeature.State()) {
			ChatFeature()
		} withDependencies: {
			$0.uuid = .incrementing
		}
		store.send(.disconnected)
		let alert = try #require(store.alert)
		store.send(.syncCompleted)
		let toast = try #require(store.toast)
		#expect(toast.message == "Chat is up to date")
		store.send(.syncCompleted)
		#expect(store.syncCount == 2)
		#expect(store.toast?.id == toast.id)
		store.send(.presentationEnded(toast.id))
		#expect(store.toast == nil)
		#expect(store.alert?.id == alert.id)
	}
}
