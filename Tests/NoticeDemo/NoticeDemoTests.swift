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
		await store.receive(\.queue.submit)
		let request = try #require(store.state.queue.pending.first)
		let rowReader = try #require(store.state.workspace.library.downloads.rows[id: file]?.$message)
		#expect(request.intent == .fileChecked(file: file, number: 1))
		#expect(rowReader.wrappedValue == nil)
		await store.send(.queue(.presentersChanged([request.id])))
		#expect(rowReader.wrappedValue == request.intent)
		await store.send(.queue(.finished(request.id)))
		await store.receive(\.queue.delegate, .requestEnded(id: request.id, reason: .dismissed))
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
		store.send(.queue(.presentersChanged([requests[2].id])))
		#expect(first.wrappedValue == nil)
		#expect(second.wrappedValue == .fileChecked(file: other, number: 1))
		store.send(.queue(.presentersChanged(Set(requests.map(\.id)))))
		#expect(first.wrappedValue == .fileChecked(file: file, number: 1))
		#expect(store.queue.pending.map(\.id) == [requests[1].id])
		store.send(.queue(.finished(requests[0].id)))
		#expect(first.wrappedValue == .fileChecked(file: file, number: 2))
		#expect(second.wrappedValue == requests[2].intent)
		store.send(.queue(.presentersChanged([requests[2].id])))
		#expect(first.wrappedValue == nil)
		store.send(.queue(.presentersChanged([requests[1].id, requests[2].id])))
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
			let id = try #require(store.queue.pending.first?.id)
			store.send(.queue(.presentersChanged([id])))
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
		store.send(.queue(.presentersChanged(Set(requests.map(\.id)))))
		#expect(store.queue.activeToasts[.bottom]?.id == requests[0].id)
		store.send(.queue(.toastAppeared(requests[0].id)))
		store.send(.queue(.finished(requests[0].id)))
		store.send(.queue(.toastAppeared(requests[1].id)))
		store.send(.retry(requests[0].id))
		store.send(.retry(requests[1].id))
		store.send(.retry(requests[1].id))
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
		store.send(.queue(.presentersChanged([offline])))
		#expect(library.header == .offline)
		library.send(.urgentUpdate)
		try await waitUntil { store.queue.pending.count == 1 }
		let update = try #require(store.queue.pending.first?.id)
		store.send(.queue(.presentersChanged([offline, update])))
		#expect(library.header == .urgentUpdate)
		#expect(store.queue.activeInline[WorkspaceNotice.header]?.intent == .urgentUpdate)
		#expect(store.queue.pending.map(\.id) == [offline])
		library.send(.connectionToggled)
		try await waitUntil { store.queue.pending.isEmpty }
		store.send(.queue(.finished(update)))
		#expect(library.header == nil)
		#expect(store.queue.inlineGrants.isEmpty)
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
		let id = try #require(store.queue.pending.first?.id)
		store.send(.queue(.presentersChanged([id])))
		store.send(.queue(.toastAppeared(id)))
		await clock.advance(by: NoticeScreenFeature.Queue.toastDuration)
		try await waitUntil { store.queue.activeToasts.isEmpty }
		await first.finish()

		let cancelled = store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 1 }
		cancelled.cancel()
		try await waitUntil { store.queue.pending.isEmpty }
		let last = store.send(row("Field notes.pdf", .failed))
		try await waitUntil { store.queue.pending.count == 1 }
		store.send(.leave)
		await last.finish()
		#expect(store.workspace.library.downloads.rows[id: "Field notes.pdf"]?.retries == 0 && store.queue.events.isEmpty)
		#expect(store.history.count == 3)
	}
}
