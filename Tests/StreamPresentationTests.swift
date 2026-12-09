import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct StreamPresentationTests {
	private func makeStore(
		clock: TestClock<Duration> = TestClock(), sync: ChatSyncClient? = nil
	) -> StoreOf<StreamFeature> {
		Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
			if let sync { $0.chatSync = sync }
		}
	}

	@Test func effectFromDeepChildStaysPendingUntilItsPresenterReports() async throws {
		let clock = TestClock()
		let (events, completion) = AsyncStream<Void>.makeStream()
		let stream = makeStore(clock: clock, sync: ChatSyncClient {
			for await _ in events { return }
			try Task.checkCancellation()
		})
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		let sheet = try #require(stream.queue.activeModal)
		stream.send(.chat(.listenForSync))
		completion.yield(())
		completion.finish()
		try await eventually { stream.queue.pending.map(\.intent) == [.chatSynced] }
		let toast = try #require(stream.queue.pending.first)
		#expect(stream.room.conversation.channel.chat.syncCount == 1)
		#expect(stream.room.conversation.channel.chat.toast?.id == toast.id)
		#expect(toast.source.fileID.hasSuffix("/ChatFeature.swift"))
		#expect(stream.queue.events.allSatisfy { $0.modifierSite == nil })

		stream.send(.queue(.modalPresenterMounted(sheet.id)))
		stream.send(.queue(.dismissModal(sheet.id)))
		#expect(stream.queue.activeModal == sheet)
		stream.send(.queue(.finished(sheet.id)))
		#expect(stream.queue.activeModal == nil && stream.queue.activeToasts.isEmpty)
		#expect(stream.queue.pending == [toast])
		await clock.advance(by: .seconds(10))
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeToasts[.top] == toast)
		stream.send(.queue(.toastAppeared(toast.id)))
		await clock.advance()
		await clock.advance(by: .seconds(3))
		stream.send(.queue(.toastAppeared(toast.id)))
		#expect(stream.queue.activeToasts[.top] == toast)
		await clock.advance(by: .seconds(1))
		try await eventually { stream.queue.activeToasts.isEmpty }
	}

	@Test func reconnectWithdrawsWaitingAlertAndLateCallbacksCannotReleaseNewGrant() throws {
		let stream = makeStore()
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		let sheet = try #require(stream.queue.activeModal)
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		stream.send(.chat(.disconnected))
		let owned = try #require(stream.room.conversation.channel.chat.alert)
		#expect(stream.queue.pending.map(\.id) == [owned.id])
		#expect(stream.queue.activeModal == sheet)
		stream.send(.chat(.reconnected))
		#expect(stream.room.conversation.channel.chat.alert == nil)
		#expect(stream.queue.pending.isEmpty)
		stream.send(.queue(.finished(sheet.id)))
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let alert = try #require(stream.queue.activeModal)
		stream.send(.queue(.modalPresenterMounted(alert.id)))
		stream.send(.queue(.dismissModal(alert.id)))
		stream.send(.queue(.alertButtonTapped(alert.id, .chat(.retry))))
		stream.send(.queue(.alertButtonTapped(alert.id, .chat(.retry))))
		#expect(stream.room.conversation.channel.chat.retries == 1)
		#expect(stream.queue.interactionCount == 1)
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		stream.send(.queue(.finished(alert.id)))
		let next = try #require(stream.queue.activeModal)
		stream.send(.queue(.finished(alert.id)))
		stream.send(.queue(.alertButtonTapped(alert.id, .chat(.retry))))
		#expect(stream.queue.activeModal == next && next.intent == .playerDetails)
		#expect(stream.room.conversation.channel.chat.retries == 1)
	}

	@Test func expiringAPendingChildDestinationAllowsTheNextDisconnectToRequestAgain() async throws {
		let clock = TestClock()
		let stream = makeStore(clock: clock)
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let expired = try #require(stream.room.conversation.channel.chat.alert?.id)
		await clock.advance(by: PresentationQueueFeature.pendingLifetime)
		try await eventually { stream.room.conversation.channel.chat.alert == nil && stream.queue.pending.isEmpty }
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let next = try #require(stream.room.conversation.channel.chat.alert?.id)
		#expect(next != expired && stream.queue.pending.map(\.id) == [next])
		stream.send(.queue(.finished(expired)))
		#expect(stream.room.conversation.channel.chat.alert?.id == next)
	}

	@Test func replacementAlertWaitsForOldNativeDismissalAndSurvivesItsLateCallbacks() throws {
		let stream = makeStore()
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let first = try #require(stream.queue.activeModal?.id)
		stream.send(.queue(.modalPresenterMounted(first)))
		stream.send(.chat(.reconnected))
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let next = try #require(stream.room.conversation.channel.chat.alert?.id)
		#expect(next != first)
		#expect(stream.queue.dismissingModalID == first && stream.queue.pending.map(\.id) == [next])
		stream.send(.queue(.alertButtonTapped(first, .chat(.retry))))
		stream.send(.queue(.finished(first)))
		#expect(stream.queue.activeModal?.id == next && stream.room.conversation.channel.chat.alert?.id == next)
		#expect(stream.room.conversation.channel.chat.retries == 0)
	}

	@Test func unreadOverlayWaitsForSheetAndDeliversOnlyItsOwnButtonOnce() throws {
		let stream = makeStore()
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		let sheet = try #require(stream.queue.activeModal)
		stream.send(.chat(.messagesReceived(3)))
		stream.reportVisiblePresenters()
		stream.send(.chat(.messagesReceived(2)))
		let prompt = try #require(stream.queue.pending.first)
		#expect(stream.queue.pending == [prompt] && prompt.kind == .overlayAlert)
		stream.send(.queue(.alertButtonTapped(prompt.id, .unreadPrompt(.markAllRead))))
		#expect(stream.room.conversation.channel.chat.unreadCount == 5)
		stream.send(.queue(.finished(sheet.id)))
		#expect(stream.queue.activeModal == prompt)
		stream.send(.queue(.alertButtonTapped(prompt.id, .chat(.retry))))
		#expect(stream.queue.activeModal == prompt && stream.room.conversation.channel.chat.retries == 0)
		stream.send(.channel(.messagePinned))
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeToasts.isEmpty)
		stream.send(.queue(.alertButtonTapped(prompt.id, .unreadPrompt(.markAllRead))))
		#expect(stream.room.conversation.channel.chat.unreadCount == 0)
		#expect(stream.queue.activeModal == nil && stream.queue.activeToasts[.bottom]?.intent == .messagePinned)
		stream.send(.chat(.messagesReceived(1)))
		stream.send(.queue(.alertButtonTapped(prompt.id, .unreadPrompt(.markAllRead))))
		#expect(stream.room.conversation.channel.chat.unreadCount == 1 && stream.queue.interactionCount == 1)
	}

	@Test func dismissingUnreadOverlayLeavesMessagesUnreadAndAdvancesQueue() throws {
		let stream = makeStore()
		stream.send(.chat(.messagesReceived(3)))
		stream.reportVisiblePresenters()
		let prompt = try #require(stream.queue.activeModal)
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		stream.send(.queue(.dismissModal(prompt.id)))
		let alert = try #require(stream.queue.activeModal)
		#expect(alert.intent == .reconnectChat)
		stream.send(.queue(.alertButtonTapped(alert.id, .unreadPrompt(.markAllRead))))
		stream.send(.queue(.alertButtonTapped(prompt.id, .unreadPrompt(.markAllRead))))
		#expect(stream.room.conversation.channel.chat.unreadCount == 3)
		#expect(stream.queue.activeModal == alert && stream.queue.interactionCount == 0)
	}

	@Test func toastsSkipAnAbsentEditorAndItsSheetKeepsItsFIFOPositionWhenTheChildMounts() async throws {
		let stream = makeStore()
		stream.send(.demo(.unmountedChild))
		try await eventually { stream.queue.pending.count == 4 }
		let owner = try #require(stream.unmountedDemoEditorID)
		let sheet = try #require(stream.queue.pending.first)
		#expect(sheet.id == stream.editors[id: owner]?.draft?.id)
		#expect(!stream.showsDemoEditor && stream.queue.availablePresenterIDs.isEmpty)
		#expect(stream.queue.activeModal == nil && stream.queue.activeToasts.isEmpty)
		let toasts = Array(stream.queue.pending.dropFirst())
		#expect(toasts.map(\.intent) == [.activity("Draft saved"), .activity("Attachment uploaded"), .activity("Message sent")])
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeToasts[.bottom] == toasts[0])
		#expect(stream.queue.pending == [sheet, toasts[1], toasts[2]])

		stream.send(.demo(.mountDemoEditor))
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeModal == nil && stream.queue.pending.first == sheet)
		stream.send(.queue(.finished(toasts[0].id)))
		#expect(stream.queue.activeModal == sheet && stream.queue.pending == [toasts[1], toasts[2]])
		stream.send(.queue(.finished(sheet.id)))
		#expect(stream.queue.activeToasts[.bottom] == toasts[1] && stream.queue.pending == [toasts[2]])
	}

	@Test func withdrawingTheAbsentEditorIgnoresLateAvailabilityAndAllowsAFreshRequest() async throws {
		let stream = makeStore()
		stream.send(.demo(.unmountedChild))
		try await eventually { stream.queue.pending.count == 4 }
		let owner = try #require(stream.unmountedDemoEditorID)
		let sheet = try #require(stream.queue.pending.first)
		stream.reportVisiblePresenters()
		stream.send(.editors(.element(id: owner, action: .draft(.dismiss))))
		#expect(stream.editors[id: owner]?.draft == nil)
		#expect(stream.queue.events.contains(.init(request: sheet, phase: .withdrawn)))
		let toasts = stream.room.conversation.channel.activities.ids
		stream.send(.queue(.presentersChanged(Set(toasts).union([sheet.id]))))
		for id in toasts { stream.send(.queue(.finished(id))) }
		#expect(stream.queue.activeModal == nil && stream.queue.pending.isEmpty)
		#expect(!stream.queue.events.contains { $0.request.id == sheet.id && $0.phase == .granted })

		stream.send(.demo(.unmountedChild))
		try await eventually { stream.queue.pending.count == 4 }
		#expect(stream.unmountedDemoEditorID != owner && stream.editors[id: owner] == nil)
		#expect(!stream.showsDemoEditor && stream.queue.pending.first?.id != sheet.id)
	}

	@Test func absentEditorExpiresWhileAvailableToastsDrainAndALateReportCannotResurrectIt() async throws {
		let clock = TestClock()
		let stream = TestStore(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
		}
		stream.exhaustivity = .off
		await stream.send(.demo(.unmountedChild))
		await stream.receive(\.room.conversation.channel.queueThreeToasts)
		let owner = try #require(stream.state.unmountedDemoEditorID)
		let sheet = try #require(stream.state.queue.pending.first)
		try #require(sheet.id == stream.state.editors[id: owner]?.draft?.id)
		let visible = stream.state.simulatedPresenterIDs
		await stream.send(.queue(.presentersChanged(visible)))
		for toast in stream.state.room.conversation.channel.activities {
			#expect(stream.state.queue.activeToasts[.bottom]?.id == toast.id)
			await stream.send(.queue(.finished(toast.id)))
		}
		#expect(stream.state.queue.activeModal == nil && stream.state.queue.pending == [sheet])
		await clock.advance(by: PresentationQueueFeature.pendingLifetime)
		await stream.receive(\.queue.expired, sheet.id)
		await stream.receive(\.editors[id: owner].presentationEnded, sheet.id)
		#expect(stream.state.editors[id: owner]?.draft == nil)
		await stream.send(.queue(.presentersChanged([sheet.id])))
		#expect(stream.state.queue.pending.isEmpty && stream.state.queue.activeModal == nil)
		#expect(stream.state.queue.invalidatedIDs == [sheet.id])
	}

	@Test func siblingDemoSubmitsBothRequestsBeforeTheAlertIsDismissed() async throws {
		let stream = makeStore()
		stream.send(.demo(.alertThenSheet))
		try await eventually { stream.queue.pending.count == 2 }
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeModal?.intent == .reconnectChat)
		#expect(stream.queue.pending.map(\.intent) == [.playerDetails])
	}

	@Test func duplicateActivityBatchesKeepEveryMessageAndGrantOnePerEdge() throws {
		let stream = makeStore()
		stream.send(.channel(.queueThreeToasts))
		stream.reportVisiblePresenters()
		stream.send(.channel(.queueThreeToasts))
		stream.reportVisiblePresenters()
		stream.send(.chat(.syncCompleted))
		stream.reportVisiblePresenters()
		let messages = ["Draft saved", "Attachment uploaded", "Message sent"]
		#expect(stream.queue.pending.count == 5)
		for message in messages + messages {
			let active = try #require(stream.queue.activeToasts[.bottom])
			#expect(active.intent == .activity(message))
			#expect(stream.queue.activeToasts[.top]?.intent == .chatSynced)
			stream.send(.queue(.finished(active.id)))
		}
		#expect(stream.queue.pending.isEmpty && stream.queue.activeToasts[.bottom] == nil)
	}

	@Test func urgentPlayerEventCancelsBothVisibleTimersAndKeepsWaitingToasts() async throws {
		let clock = TestClock()
		let stream = makeStore(clock: clock)
		stream.send(.chat(.syncCompleted))
		stream.reportVisiblePresenters()
		stream.send(.channel(.messagePinned))
		stream.reportVisiblePresenters()
		for toast in stream.queue.activeToasts.values { stream.send(.queue(.toastAppeared(toast.id))) }
		stream.send(.channel(.queueThreeToasts))
		stream.reportVisiblePresenters()
		stream.send(.player(.attentionRequired))
		stream.reportVisiblePresenters()
		let sheet = try #require(stream.queue.activeModal)
		#expect(sheet.intent == .playerNeedsAttention)
		#expect(stream.queue.displayedToasts.isEmpty && stream.queue.activeToasts.isEmpty)
		#expect(stream.queue.events.filter { $0.phase == .cancelled }.count == 2)
		#expect(stream.room.conversation.channel.chat.toast == nil && stream.room.conversation.channel.toast == nil)
		await clock.advance(by: .seconds(5))
		#expect(stream.queue.activeModal == sheet && stream.queue.pending.count == 3)
		stream.send(.queue(.finished(sheet.id)))
		#expect(stream.queue.activeToasts[.bottom]?.intent == .activity("Draft saved"))
	}

	@Test func reconnectReleasesBeforeNativeMountAndWaitsForAMountedNativeAlert() throws {
		let stream = makeStore()
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let first = try #require(stream.queue.activeModal)
		stream.send(.channel(.messagePinned))
		stream.reportVisiblePresenters()
		stream.send(.chat(.reconnected))
		#expect(stream.queue.activeModal == nil && stream.queue.activeToasts[.bottom] != nil)
		let toast = try #require(stream.queue.activeToasts[.bottom])
		stream.send(.queue(.finished(toast.id)))
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		let mounted = try #require(stream.queue.activeModal)
		stream.send(.queue(.modalPresenterMounted(mounted.id)))
		stream.send(.chat(.reconnected))
		stream.send(.queue(.alertButtonTapped(mounted.id, .chat(.retry))))
		#expect(stream.queue.dismissingModalID == mounted.id && stream.queue.interactionCount == 0)
		stream.send(.queue(.finished(first.id)))
		#expect(stream.queue.activeModal == mounted)
		stream.send(.queue(.finished(mounted.id)))
		#expect(stream.queue.activeModal == nil)
	}

	@Test func urgentPlayerEventUpgradesAnAlreadyPendingSheet() throws {
		let stream = makeStore()
		stream.send(.chat(.syncCompleted))
		stream.reportVisiblePresenters()
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		let pending = try #require(stream.queue.pending.first)
		stream.send(.player(.attentionRequired))
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeModal?.id == pending.id)
		#expect(stream.queue.activeModal?.intent == .playerNeedsAttention)
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeToasts.isEmpty && stream.queue.pending.isEmpty)
	}

	@Test func twoEditorsKeepTheirDraftsAndSavedToastWaitsForNativeDismissal() async throws {
		let clock = TestClock()
		let stream = makeStore(clock: clock)
		let owners = stream.editors.map(\.owner)
		let a = owners[0], b = owners[1]
		stream.send(.demo(.queueEditors))
		try await eventually { stream.queue.pending.count == 2 }
		stream.reportVisiblePresenters()
		#expect(stream.queue.pending.map(\.intent) == [.edit(b)])
		let first = try #require(stream.queue.activeModal)
		#expect(first.intent == .edit(a))
		#expect(stream.editors[id: b.id]?.draft?.id == stream.queue.pending.first?.id)
		stream.send(.queue(.modalPresenterMounted(first.id)))
		stream.send(.editors(.element(id: a.id, action: .draft(.presented(.textChanged(first.id, "Alpha"))))))
		stream.send(.editors(.element(id: a.id, action: .draft(.presented(.saveTapped(first.id))))))
		try await eventually { stream.queue.dismissingModalID == first.id }
		await clock.advance(by: .milliseconds(100))
		let saved = StreamPresentationIntent.activity("Editor A saved")
		try await eventually { stream.queue.pending.map(\.intent) == [.edit(b), saved] }
		stream.reportVisiblePresenters()
		#expect(stream.queue.activeToasts.isEmpty && stream.editors[id: a.id]?.savedText == "Alpha")
		stream.send(.queue(.finished(first.id)))
		let second = try #require(stream.queue.activeModal)
		#expect(second.intent == .edit(b))
		try await eventually { stream.editors[id: b.id]?.draft?.id == second.id }
		stream.send(.queue(.finished(first.id)))
		stream.send(.editors(.element(id: b.id, action: .draft(.presented(.saveTapped(first.id))))))
		#expect(stream.queue.activeModal == second && stream.queue.modalDismissal == nil)
		stream.send(.queue(.modalPresenterMounted(second.id)))
		stream.send(.editors(.element(id: b.id, action: .draft(.presented(.textChanged(second.id, "Discard"))))))
		stream.send(.editors(.element(id: b.id, action: .draft(.presented(.cancelTapped(second.id))))))
		#expect(stream.queue.activeToasts.isEmpty)
		stream.send(.queue(.finished(second.id)))
		#expect(stream.editors[id: b.id]?.savedText == "")
		#expect(stream.queue.activeToasts[.bottom]?.intent == saved && stream.queue.pending.isEmpty)
		#expect(stream.queue.events.filter { $0.request.intent == saved && $0.phase == .granted }.count == 1)
	}

	@Test func removingWaitingEditorWithdrawsItsRequestAndReplacementHasANewIdentity() async throws {
		let stream = makeStore()
		let a = stream.editors[0].owner, b = stream.editors[1].owner
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		let blocker = try #require(stream.queue.activeModal)
		stream.send(.demo(.queueEditors))
		try await eventually { stream.queue.pending.count == 2 }
		let removed = try #require(stream.queue.pending.last)
		stream.send(.removeEditor(b.id))
		#expect(stream.queue.pending.map(\.intent) == [.edit(a)] && stream.editors[id: b.id] == nil)
		#expect(stream.queue.events.contains(.init(request: removed, phase: .withdrawn)))
		stream.send(.demo(.queueEditors))
		try await eventually { stream.queue.pending.count == 2 }
		stream.reportVisiblePresenters()
		let replacement = stream.editors[1].owner
		#expect(replacement.id != b.id && replacement.name == b.name)
		stream.send(.queue(.finished(blocker.id)))
		let first = try #require(stream.queue.activeModal)
		stream.send(.queue(.finished(first.id)))
		let next = try #require(stream.queue.activeModal)
		stream.send(.queue(.finished(removed.id)))
		#expect(stream.queue.activeModal == next && next.intent == .edit(replacement))
	}

	private func eventually(_ check: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
		let clock = ContinuousClock()
		let deadline = clock.now.advanced(by: .seconds(2))
		while !check(), clock.now < deadline { try await clock.sleep(for: .milliseconds(5)) }
		try #require(check(), sourceLocation: sourceLocation)
	}
}
