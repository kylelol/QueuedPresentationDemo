import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct NoticeDemoTests {
	private func screen(_ clock: TestClock<Duration> = TestClock()) -> StoreOf<NoticeScreenFeature> {
		Store(initialState: NoticeScreenFeature.State(name: "Library")) { NoticeScreenFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.notices = .liveValue
			$0.presentationClock = AnyClock(clock)
			$0.continuousClock = clock
		}
	}

	private func row(_ id: String, _ action: NoticeDownloadRow.Action) -> NoticeScreenFeature.Action {
		.workspace(.library(.downloads(.rows(.element(id: id, action: action)))))
	}

	private func waitUntil(_ condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
		let clock = ContinuousClock()
		let deadline = clock.now.advanced(by: .seconds(3))
		while !condition() && clock.now < deadline { try await clock.sleep(for: .milliseconds(5)) }
		try #require(condition(), sourceLocation: location)
	}

	@Test func rowHandlesRetryWithoutMountingAPresenter() async {
		let store = TestStore(initialState: NoticeDownloadRow.State(id: "Field notes.pdf")) { NoticeDownloadRow() } withDependencies: {
			var notices = NoticeClient.liveValue
			notices.awaitResponse = { notice, _ in
				#expect(notice == .downloadFailed(file: "Field notes.pdf"))
				return .retryTapped
			}
			$0.notices = notices
		}
		await store.send(.failed)
		await store.receive(\.retryTapped) { $0.retries = 1 }
	}

	@Test func screenTestStoreDrivesARealRowThroughTheQueue() async throws {
		let store = TestStore(initialState: NoticeScreenFeature.State(name: "Personal")) {
			NoticeScreenFeature()
		} withDependencies: {
			$0.uuid = .incrementing
			$0.notices = .liveValue
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		store.exhaustivity = .off
		let file = "Field notes.pdf"
		await store.send(.enter)
		await store.send(row(file, .checkFile))
		await store.receive(\.received)
		await store.receive(\.queue.command)
		let request = try #require(store.state.queue.pending.first)
		let rowReader = try #require(store.state.workspace.library.downloads.rows[id: file]?.$message)
		#expect(request.intent == .fileChecked(file: file, number: 1))
		#expect(rowReader.wrappedValue == nil)
		await store.send(row(file, .notice(.mounted(rowReader.kind, UUID()))))
		await store.receive(\.received)
		await store.receive(\.queue.slot)
		#expect(rowReader.wrappedValue == request.intent)
		let turn = try #require(rowReader.grant?.turn)
		await store.send(row(file, .notice(.appeared(turn, .init()))))
		await store.receive(\.queue.inlineAppeared)
		await store.send(row(file, .notice(.interaction(turn, .doneTapped))))
		await store.receive(\.queue.slot, .interaction(turn, .doneTapped))
		#expect(store.state.queue.events.last?.phase == .finished)
		#expect(rowReader.wrappedValue == nil)
		await store.send(.leave)
		await store.receive(\.queue.endVisit)
		await store.finish()
	}

	@Test func unmountedRowWaitsWhileAnotherRowRendersAndEachSlotKeepsItsOrder() async throws {
		let store = screen()
		store.send(.enter)
		defer { store.send(.leave) }
		let file = "Field notes.pdf", other = "Trail map.pdf"
		let rows = store.workspace.library.downloads.rows
		let first = try #require(rows[id: file]?.$message)
		let second = try #require(rows[id: other]?.$message)
		store.send(row(file, .checkFile))
		store.send(row(file, .checkFile))
		store.send(row(other, .checkFile))
		try await waitUntil { store.queue.pending.count == 3 }
		let requests = store.queue.pending
		let token = UUID()
		store.send(.queue(.slot(.mounted(second.kind, UUID()))))
		#expect(first.wrappedValue == nil)
		#expect(second.wrappedValue == .fileChecked(file: other, number: 1))
		store.send(.queue(.slot(.mounted(first.kind, token))))
		#expect(first.wrappedValue == .fileChecked(file: file, number: 1))
		#expect(store.queue.pending.map(\.id) == [requests[1].id])
		let turn = try #require(first.grant?.turn)
		store.send(.queue(.slot(.appeared(turn, .init()))))
		store.send(.queue(.slot(.interaction(turn, .doneTapped))))
		#expect(first.wrappedValue == .fileChecked(file: file, number: 2))
		#expect(second.wrappedValue == requests[2].intent)
		let old = try #require(first.grant?.turn)
		store.send(.queue(.slot(.unmounted(first.kind, token))))
		#expect(first.wrappedValue == nil)
		store.send(.queue(.slot(.mounted(first.kind, UUID()))))
		let fresh = try #require(first.grant?.turn)
		#expect(old.requestID == fresh.requestID && old.id != fresh.id)
		store.send(.queue(.slot(.appeared(fresh, .init()))))
		store.send(.queue(.slot(.interaction(old, .doneTapped))))
		store.send(.queue(.slot(.interaction(fresh, .retryTapped))))
		#expect(store.queue.interactionCount == 1)
		#expect(first.wrappedValue == requests[1].intent)
	}

	@Test func sameFileInTwoWorkspacesHasIndependentReadersThatSurviveAVisitReset() async throws {
		let a = screen(), b = screen()
		let file = "Field notes.pdf"
		let personal = try #require(a.workspace.library.downloads.rows[id: file]?.$message)
		let shared = try #require(b.workspace.library.downloads.rows[id: file]?.$message)
		a.send(.enter)
		b.send(.enter)
		defer { a.send(.leave); b.send(.leave) }
		func checkFile(in store: StoreOf<NoticeScreenFeature>) async throws {
			store.send(row(file, .checkFile))
			try await waitUntil { store.queue.pending.count == 1 }
			store.send(.queue(.slot(.mounted(.inline(WorkspaceNotice.row(file)), UUID()))))
		}
		try await checkFile(in: a)
		#expect(personal.wrappedValue == .fileChecked(file: file, number: 1))
		#expect(shared.wrappedValue == nil)
		try await checkFile(in: b)
		a.send(row(file, .checkFile))
		try await waitUntil { a.queue.pending.count == 1 }
		a.send(.leave)
		#expect(personal.wrappedValue == nil && a.queue.pending.isEmpty)
		#expect(shared.wrappedValue == .fileChecked(file: file, number: 1))
		a.send(.enter)
		#expect(personal.wrappedValue == nil)
		try await checkFile(in: a)
		#expect(personal.wrappedValue == .fileChecked(file: file, number: 3))
		#expect(shared.wrappedValue == .fileChecked(file: file, number: 1))
	}

	@Test func twoRowsReceiveOnlyTheirOwnToastResultAndHistoryWaitsForItsTurn() async throws {
		let store = screen()
		store.send(.enter)
		defer { store.send(.leave) }
		store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 1 }
		store.send(row("Trail map.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 2 }
		store.send(.workspace(.library(.showHistory)))
		try await waitUntil { store.queue.pending.count == 3 }
		let requests = store.queue.pending
		let workspace = store.scope(state: \.workspace, action: \.workspace)
		workspace.send(.notice(.mounted(.toast(.bottom), UUID())))
		workspace.send(.notice(.mounted(.overlayAlert, UUID())))
		try await waitUntil { workspace.bottom == requests[0].intent }
		let first = try #require(workspace.presented(\.$bottom))
		first.appeared()
		first.send(.swiped)
		try await waitUntil { workspace.bottom == nil && store.queue.exiting.count == 1 }
		#expect(store.queue.activeToasts[.bottom]?.id == requests[0].id)
		first.exitCompleted()
		try await waitUntil { workspace.bottom == requests[1].intent }
		let second = try #require(workspace.presented(\.$bottom))
		second.appeared()
		first.send(.retryTapped)
		second.send(.retryTapped)
		second.send(.retryTapped)
		first.exitCompleted()
		try await waitUntil { workspace.bottom == nil }
		#expect(store.queue.activeModal == nil)
		#expect(store.history.count == 2)
		#expect(store.queue.interactionCount == 2)
		second.exitCompleted()
		second.exitCompleted()
		try await waitUntil { store.workspace.library.downloads.rows[id: "Trail map.pdf"]?.retries == 1 }
		#expect(store.workspace.library.downloads.rows[id: "Field notes.pdf"]?.retries == 0)
		#expect(store.queue.activeModal?.intent == .activityHistory)
		#expect(store.history.map(\.message) == ["Field notes.pdf failed", "Trail map.pdf failed", "Retried Trail map.pdf"])
	}

	@Test func urgentHeaderDefersOfflineAndReconnectWithdrawsItWhileHidden() async throws {
		let store = screen()
		store.send(.enter)
		defer { store.send(.leave) }
		let library = store.scope(state: \.workspace.library, action: \.workspace.library)
		library.send(.connectionToggled)
		try await waitUntil { store.queue.pending.count == 1 }
		let offline = try #require(store.queue.pending.first?.id)
		library.send(.notice(.mounted(.inline(WorkspaceNotice.header), UUID())))
		try await waitUntil { library.header == .offline }
		library.send(.urgentUpdate)
		try await waitUntil { library.header == .urgentUpdate }
		let update = try #require(library.presented(\.$header))
		update.appeared()
		#expect(store.queue.activeInline[WorkspaceNotice.header]?.intent == .urgentUpdate)
		#expect(store.queue.pending.map(\.id) == [offline])
		library.send(.connectionToggled)
		try await waitUntil { store.queue.pending.isEmpty }
		update.send(.acknowledged)
		try await waitUntil { library.header == nil }
		#expect(store.queue.inlineGrants.isEmpty)
	}

	@Test func tipDurationStartsOnAppearanceAndCooldownDoesNotBlockAnotherSlot() async throws {
		let clock = TestClock()
		let store = screen(clock)
		store.send(.enter)
		defer { store.send(.leave) }
		let downloads = store.scope(state: \.workspace.library.downloads, action: \.workspace.library.downloads)
		let kind = QueuedPresentationKind.inline(WorkspaceNotice.tip)
		downloads.send(.notice(.mounted(kind, UUID())))
		downloads.send(.queueTip)
		try await waitUntil { downloads.tip != nil }
		let first = try #require(downloads.presented(\.$tip))
		downloads.send(.queueTip)
		try await waitUntil { store.queue.pending.count == 1 }
		await clock.advance(by: .seconds(6))
		#expect(downloads.lastTipOutcome == nil && downloads.presented(\.$tip)?.id == first.id)
		first.appeared()
		try await waitUntil { store.queue.inlineGrants[WorkspaceNotice.tip]?.appeared == true }
		await clock.advance(by: .seconds(4))
		#expect(downloads.tip == .downloadTip)
		await clock.advance(by: .seconds(1))
		try await waitUntil { downloads.lastTipOutcome == .ended(.timedOut) }
		#expect(downloads.tip == nil && store.queue.pending.count == 1)
		store.send(.queue(.slot(.mounted(.inline(WorkspaceNotice.header), UUID()))))
		store.send(.workspace(.library(.urgentUpdate)))
		try await waitUntil { store.workspace.library.header == .urgentUpdate }
		await clock.advance(by: .milliseconds(999))
		#expect(downloads.tip == nil)
		await clock.advance(by: .milliseconds(1))
		try await waitUntil { downloads.tip != nil }
		let second = try #require(downloads.presented(\.$tip))
		#expect(second.id != first.id)
		second.appeared()
		first.send(.doneTapped)
		second.send(.doneTapped)
		try await waitUntil { downloads.lastTipOutcome == .ended(.dismissed) }
		#expect(store.queue.interactionCount == 1 && store.queue.coolingDown[kind] == second.id)
		store.send(.leave)
		#expect(store.queue.coolingDown.isEmpty && store.grants.isEmpty)
	}

	@Test func sheetSwipeWaitsForExitAndPreviousTurnCannotCloseItsSuccessor() async throws {
		let store = screen()
		store.send(.enter)
		defer { store.send(.leave) }
		let workspace = store.scope(state: \.workspace, action: \.workspace)
		workspace.send(.notice(.mounted(.sheet, UUID())))
		for first in [SheetPredecessor.toast, .history] {
			store.send(.queue(.submit(id: UUID(), intent: .exampleSheet(after: first), source: .init())))
		}
		try await waitUntil { workspace.sheet != nil }
		let sheet = try #require(workspace.presented(\.$sheet))
		sheet.appeared()
		sheet.send(.swiped)
		try await waitUntil { store.queue.dismissingModalID == sheet.id }
		#expect(workspace.sheet == nil && store.queue.pending.count == 1)
		sheet.exitCompleted()
		try await waitUntil { workspace.sheet == .exampleSheet(after: .history) }
		let successor = try #require(workspace.presented(\.$sheet))
		successor.appeared()
		sheet.exitCompleted()
		sheet.send(.doneTapped)
		try await waitUntil { store.queue.mountedModalID == successor.id }
		#expect(store.queue.dismissingModalID == nil && store.queue.interactionCount == 1)
		store.send(.leave)
		store.send(.enter)
		successor.exitCompleted()
		try await waitUntil { store.queue.visibility == .selected && store.queue.events.isEmpty }
		#expect(store.grants.isEmpty)
	}

	@Test func repeatedPostsUseTheIntentPolicyAndDetachedRetryCannotLogPhantomActivity() async throws {
		let store = screen()
		store.send(.enter)
		defer { store.send(.leave) }
		let workspace = store.scope(state: \.workspace, action: \.workspace)
		let listener = store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 1 }
		listener.cancel()
		await listener.finish()
		workspace.send(.notice(.mounted(.toast(.bottom), UUID())))
		workspace.send(.library(.showHistory))
		workspace.send(.library(.showHistory))
		try await waitUntil { store.queue.events.last?.phase == .coalesced }
		#expect(store.queue.pending.map(\.intent) == [.activityHistory])
		let toast = try #require(workspace.presented(\.$bottom))
		toast.appeared()
		toast.send(.retryTapped)
		toast.exitCompleted()
		try await waitUntil { store.queue.activeToasts.isEmpty }
		#expect(store.history.map(\.message) == ["Field notes.pdf failed"])
		#expect(store.workspace.library.downloads.rows[0].retries == 0)
	}

	private enum TimedModal: QueuedPresentationIntent {
		case sheet, overlay
		var title: String { "Timed modal" }
		var kind: QueuedPresentationKind { self == .sheet ? .sheet : .overlayAlert }
		var timing: PresentationTiming { .init(duration: .seconds(2), cooldown: .seconds(1)) }
	}

	@Test func modalTimeoutHoldsTheSlotThroughExitAndCooldown() async throws {
		typealias Queue = PresentationQueueFeature<TimedModal>
		for intent in [TimedModal.sheet, .overlay] {
			let clock = TestClock<Duration>()
			let queue = Store(initialState: Queue.State()) { Queue() } withDependencies: {
				$0.presentationClock = AnyClock(clock)
			}
			let id = UUID()
			queue.send(.slot(.mounted(intent.kind, UUID())))
			queue.send(.submit(id: id, intent: intent, source: .init()))
			queue.send(.submit(id: UUID(), intent: intent, source: .init()))
			let turn = try #require(queue.state.currentTurn(id))
			queue.send(.slot(.appeared(turn, .init())))
			try await waitUntil { queue.events.last?.phase == .appeared }
			await clock.advance(by: .seconds(2))
			try await waitUntil { queue.exiting[id] == .timedOut }
			#expect(queue.activeModal?.id == id && queue.pending.count == 1)
			queue.send(.slot(.exitCompleted(turn)))
			#expect(queue.activeModal == nil && queue.events.last?.phase == .timedOut)
			await clock.advance(by: .seconds(1))
			try await waitUntil { queue.activeModal != nil && queue.pending.isEmpty }
		}
	}

	@Test func delayedFailureBelongsToOriginalVisitAndCannotLeakIntoEitherWorkspace() async throws {
		let clock = TestClock()
		let a = screen(clock), b = screen(clock)
		a.send(.enter)
		let delayed = a.send(row("Field notes.pdf", .delayedFailure))
		await clock.advance()
		a.send(.leave)
		b.send(.enter)
		a.send(.enter)
		await clock.advance(by: .seconds(3))
		await delayed.finish()
		#expect(a.queue.pending.isEmpty && b.queue.pending.isEmpty)
		#expect(a.history.isEmpty && b.history.isEmpty)
		a.send(.leave)
		b.send(.leave)
	}

	@Test func waitingCallersFinishOnTimeoutCancellationAndLeaving() async throws {
		let clock = TestClock()
		let store = screen(clock)
		store.send(.enter)
		let first = store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 1 }
		let workspace = store.scope(state: \.workspace, action: \.workspace)
		let token = UUID()
		workspace.send(.notice(.mounted(.toast(.bottom), token)))
		try await waitUntil { workspace.bottom != nil }
		let toast = try #require(workspace.presented(\.$bottom))
		toast.appeared()
		try await waitUntil { store.queue.displayedToasts.contains(toast.id) }
		await clock.advance(by: NoticeScreenFeature.Queue.toastDuration)
		try await waitUntil { store.queue.exiting[toast.id] == .timedOut }
		workspace.send(.notice(.unmounted(.toast(.bottom), token)))
		try await waitUntil { store.queue.activeToasts.isEmpty }
		await first.finish()

		let cancelled = store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 1 }
		cancelled.cancel()
		await cancelled.finish()
		#expect(store.queue.pending.count == 1)
		let last = store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 2 }
		store.send(.leave)
		await last.finish()
		#expect(store.workspace.library.downloads.rows[id: "Field notes.pdf"]?.retries == 0 && store.queue.events.isEmpty)
		#expect(store.history.count == 3)
	}
}
