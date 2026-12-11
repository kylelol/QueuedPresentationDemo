import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct StreamPagesTests {
	private func makeStore(clock: TestClock<Duration> = TestClock(), uuid: UUIDGenerator = .incrementing) -> StoreOf<StreamPagesFeature> {
		Store(initialState: StreamPagesFeature.State()) { StreamPagesFeature() } withDependencies: {
			$0.uuid = uuid
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
			$0.chatSync = ChatSyncClient { throw CancellationError() }
		}
	}

	private func timedStore(clock: TestClock<Duration>, uuid: UUIDGenerator = .incrementing) -> TestStoreOf<StreamPagesFeature> {
		let store = TestStore(initialState: StreamPagesFeature.State()) { StreamPagesFeature() } withDependencies: {
			$0.uuid = uuid
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
			$0.chatSync = ChatSyncClient { throw CancellationError() }
		}
		store.exhaustivity = .off
		return store
	}

	@Test func delayedEventOnHiddenRoomIsDiscardedWhileTheSelectedRoomHandlesItsOwnAlert() async throws {
		let clock = TestClock()
		let pager = makeStore(clock: clock)
		let a = pager.pages[0].id, b = pager.pages[1].id
		pager.send(.appeared)
		pager.send(.pages(.element(id: a, action: .demo(.delayedAttention))))
		await clock.advance()
		pager.send(.select(b))
		pager.send(.pages(.element(id: b, action: .chat(.disconnected))))
		let alertID = try #require(pager.pages[id: b]?.room.conversation.channel.chat.$alert.entries.first?.id)
		pager.send(.pages(.element(id: b, action: .queue(.presentersChanged([alertID])))))
		let alert = try #require(pager.pages[id: b]?.queue.activeModal)
		await clock.advance(by: .seconds(5))
		#expect(pager.pages[id: a]?.queue.pending.isEmpty == true)
		#expect(pager.pages[id: a]?.player.details == nil && pager.pages[id: a]?.player.$details.entries.isEmpty == true)
		#expect(pager.pages[id: a]?.queue.activeModal == nil)
		#expect(pager.pages[id: b]?.queue.activeModal == alert)
		pager.send(.pages(.element(id: b, action: .queue(.modalPresenterMounted(alert.id)))))
		pager.send(.pages(.element(id: b, action: .queue(.alertButtonTapped(alert.id, .chat(.retry))))))
		pager.send(.pages(.element(id: b, action: .queue(.finished(alert.id)))))
		#expect(pager.pages[id: b]?.room.conversation.channel.chat.retries == 1)
		#expect(pager.pages[id: a]?.room.conversation.channel.chat.retries == 0)
		pager.send(.select(a))
		#expect(pager.pages[id: a]?.queue.events.isEmpty == true)
		#expect(pager.pages[id: a]?.queue.activeModal == nil)
		#expect(pager.pages[id: b]?.queue.events.isEmpty == true)
	}

	@Test func leavingFlushesTheActiveToastPendingToastsHistoryAndTimers() async throws {
		let clock = TestClock()
		let pager = timedStore(clock: clock)
		let a = pager.state.pages[0].id, b = pager.state.pages[1].id
		await pager.send(.pages(.element(id: a, action: .channel(.queueThreeToasts))))
		let ids = try #require(pager.state.pages[id: a]?.room.conversation.channel.$activityToast.entries.map(\.id))
		await pager.send(.pages(.element(id: a, action: .queue(.presentersChanged(Set(ids))))))
		let first = try #require(pager.state.pages[id: a]?.queue.activeToasts[.bottom])
		await pager.send(.pages(.element(id: a, action: .queue(.toastAppeared(first.id)))))
		#expect(pager.state.pages[id: a]?.queue.pending.count == 2)

		await pager.send(.select(b))
		await pager.receive(\.pages[id: a].queue.endVisit)
		let hidden = try #require(pager.state.pages[id: a])
		#expect(hidden.queue == .init(queueID: a, visibility: .offscreen))
		await pager.send(.pages(.element(id: a, action: .queue(.finished(first.id)))))
		await pager.send(.pages(.element(id: a, action: .queue(.presentersChanged(Set(ids))))))
		await pager.send(.select(a))
		await pager.receive(\.pages[id: a].queue.resumeAdmissions)
		#expect(pager.state.pages[id: a]?.queue == .init(queueID: a))
		#expect(pager.state.pages[id: a]?.room.conversation.channel.$activityToast.entries.isEmpty == true)
		await pager.skipReceivedActions(strict: false)
		pager.exhaustivity = .on
		await pager.finish()
	}

	@Test func equalRequestIDsAndLateCallbacksAreScopedToTheirPages() async throws {
		let clock = TestClock()
		let sameID = UUID()
		let pager = timedStore(clock: clock, uuid: .constant(sameID))
		let a = pager.state.pages[0].id, b = pager.state.pages[1].id
		for id in [a, b] {
			await pager.send(.select(id))
			await pager.send(.pages(.element(id: id, action: .channel(.messagePinned))))
			await pager.send(.pages(.element(id: id, action: .queue(.presentersChanged([sameID])))))

			#expect(pager.state.pages[id: id]?.queue.activeToasts[.bottom]?.intent == .messagePinned)
			#expect(pager.state.pages[id: id]?.queue.activeToasts[.bottom]?.id == sameID)
			await pager.send(.pages(.element(id: id, action: .queue(.toastAppeared(sameID)))))
		}
		await pager.send(.pages(.element(id: a, action: .queue(.finished(sameID)))))
		await pager.send(.pages(.element(id: a, action: .queue(.finished(sameID)))))
		#expect(pager.state.pages[id: a]?.queue.activeToasts.isEmpty == true)
		#expect(pager.state.pages[id: b]?.queue.activeToasts[.bottom]?.id == sameID)
		await clock.advance(by: .seconds(4))
		await pager.receive(\.pages[id: b].queue.toastTimedOut, sameID)
		#expect(pager.state.pages[id: b]?.queue.activeToasts.isEmpty == true)
		#expect(pager.state.pages[id: b]?.queue.events.filter { $0.phase == .timedOut }.count == 1)
	}

	@Test func switchingDuringMountedSheetWaitsForNativeDismissalBeforeOpeningOtherHost() throws {
		let pager = makeStore()
		let a = pager.pages[0].id, b = pager.pages[1].id
		pager.send(.pages(.element(id: a, action: .player(.openDetails))))
		let sheetID = try #require(pager.pages[id: a]?.player.$details.entries.first?.id)
		pager.send(.pages(.element(id: a, action: .queue(.presentersChanged([sheetID])))))
		let sheet = try #require(pager.pages[id: a]?.queue.activeModal)
		pager.send(.pages(.element(id: a, action: .queue(.modalPresenterMounted(sheet.id)))))
		pager.send(.pages(.element(id: a, action: .chat(.disconnected))))
		pager.send(.select(b))
		#expect(pager.selectedID == a && pager.selectionAfterDismissal == b)
		#expect(pager.pages[id: b]?.queue.activeModal == nil)
		pager.send(.pages(.element(id: a, action: .queue(.dismissModal(sheet.id)))))
		#expect(pager.selectedID == a)
		pager.send(.pages(.element(id: a, action: .queue(.finished(sheet.id)))))
		#expect(pager.selectedID == b && pager.selectionAfterDismissal == nil)
		#expect(pager.pages[id: a]?.queue == .init(queueID: a, visibility: .offscreen))
		#expect(pager.pages[id: a]?.room.conversation.channel.chat.$alert.entries.isEmpty == true)
		#expect(pager.pages[id: a]?.room.conversation.channel.chat.connected == false)
		#expect(pager.pages[id: a]?.queue.activeModal == nil)
		pager.send(.pages(.element(id: b, action: .player(.openDetails))))
		let otherID = try #require(pager.pages[id: b]?.player.$details.entries.first?.id)
		pager.send(.pages(.element(id: b, action: .queue(.presentersChanged([otherID])))))
		let otherSheet = try #require(pager.pages[id: b]?.queue.activeModal)
		pager.send(.pages(.element(id: a, action: .queue(.finished(sheet.id)))))
		#expect(pager.pages[id: b]?.queue.activeModal == otherSheet)
	}

	@Test func customAlertResponseClearsOnlyTheRequestingRoomsUnreadMessages() throws {
		let pager = makeStore(uuid: .constant(UUID()))
		let a = pager.pages[0].id, b = pager.pages[1].id
		pager.send(.pages(.element(id: a, action: .chat(.messagesReceived(2)))))
		let firstID = try #require(pager.pages[id: a]?.room.conversation.channel.chat.$unreadPrompt.entries.first?.id)
		pager.send(.pages(.element(id: a, action: .queue(.presentersChanged([firstID])))))
		let first = try #require(pager.pages[id: a]?.queue.activeModal)
		pager.send(.select(b))
		pager.send(.pages(.element(id: b, action: .chat(.messagesReceived(3)))))
		let secondID = try #require(pager.pages[id: b]?.room.conversation.channel.chat.$unreadPrompt.entries.first?.id)
		pager.send(.pages(.element(id: b, action: .queue(.presentersChanged([secondID])))))
		let second = try #require(pager.pages[id: b]?.queue.activeModal)
		#expect(first.id == second.id)
		pager.send(.pages(.element(id: b, action: .queue(.alertButtonTapped(second.id, .unreadPrompt(.markAllRead))))))
		#expect(pager.pages[id: b]?.room.conversation.channel.chat.unreadCount == 0)
		pager.send(.select(a))
		#expect(pager.pages[id: a]?.queue.activeModal == nil)
		#expect(pager.pages[id: a]?.room.conversation.channel.chat.$unreadPrompt.entries.isEmpty == true)
		#expect(pager.pages[id: a]?.room.conversation.channel.chat.unreadCount == 2)
	}

	@Test func offscreenActionsKeepDomainChangesAndDiscardTheirPresentations() throws {
		let pager = makeStore()
		let a = pager.pages[0].id, b = pager.pages[1].id
		pager.send(.pages(.element(id: b, action: .chat(.messagesReceived(3)))))
		pager.send(.pages(.element(id: b, action: .chat(.syncCompleted))))
		pager.send(.pages(.element(id: b, action: .channel(.queueThreeToasts))))
		pager.send(.pages(.element(id: b, action: .queue(.command(.request(.messagePinned))))))
		let hidden = try #require(pager.pages[id: b])
		let chat = hidden.room.conversation.channel.chat
		#expect(chat.unreadCount == 3 && chat.syncCount == 1)
		#expect(chat.$unreadPrompt.entries.isEmpty && chat.$toast.entries.isEmpty)
		#expect(hidden.room.conversation.channel.$activityToast.entries.isEmpty)
		#expect(hidden.queue == .init(queueID: b, visibility: .offscreen))

		pager.send(.select(b))
		#expect(pager.pages[id: b]?.queue == .init(queueID: b))
		pager.send(.pages(.element(id: b, action: .chat(.messagesReceived(1)))))
		let promptID = try #require(pager.pages[id: b]?.room.conversation.channel.chat.$unreadPrompt.entries.first?.id)
		#expect(pager.pages[id: b]?.room.conversation.channel.chat.unreadPrompt == nil)
		pager.send(.pages(.element(id: b, action: .queue(.presentersChanged([promptID])))))
		#expect(pager.pages[id: b]?.queue.activeModal?.id == promptID)
		#expect(pager.pages[id: b]?.room.conversation.channel.chat.unreadPrompt?.count == 4)
		#expect(pager.pages[id: a]?.queue.events.isEmpty == true)
	}

	@Test func leavingClearsAnUnmountedEditorDraftEvenIfItsPresenterReportsLate() throws {
		let pager = makeStore()
		let a = pager.pages[0].id, b = pager.pages[1].id
		let editorID = try #require(pager.pages[id: a]?.editors.first?.id)
		pager.send(.pages(.element(id: a, action: .editors(.element(id: editorID, action: .editTapped)))))
		let draftID = try #require(pager.pages[id: a]?.editors[id: editorID]?.$draft.entries.first?.id)
		pager.send(.select(b))
		pager.send(.select(a))
		pager.send(.pages(.element(id: a, action: .queue(.presentersChanged([draftID])))))
		#expect(pager.pages[id: a]?.editors[id: editorID]?.$draft.entries.isEmpty == true)
		#expect(pager.pages[id: a]?.queue.events.isEmpty == true)
		#expect(pager.pages[id: a]?.queue.activeModal == nil)
	}

	@Test func leavingFeatureOwnedTabEndsTheVisitAndReturningAllowsNewRequests() throws {
		let pager = makeStore()
		let id = pager.selectedID
		pager.send(.pages(.element(id: id, action: .channel(.queueThreeToasts))))
		#expect(pager.pages[id: id]?.queue.pending.count == 3)
		pager.send(.tabHidden)
		pager.send(.pages(.element(id: id, action: .channel(.messagePinned))))
		#expect(pager.pages[id: id]?.queue == .init(queueID: id, visibility: .offscreen))
		pager.send(.appeared)
		pager.send(.pages(.element(id: id, action: .channel(.messagePinned))))
		#expect(pager.pages[id: id]?.queue.pending.map(\.intent) == [.messagePinned])
		pager.send(.tabHidden)
	}
}
