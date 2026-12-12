import ComposableArchitecture
import SwiftUI
import Testing
@testable import QueuedPresentationDemo

// Mount the actual pages with separate stores. Each host must discover its own presenters.
extension MountedPresenterTests {
	@MainActor
	private struct Libraries {
		let clock: TestClock<Duration>
		let owned: StoreOf<OwnedScreenFeature>
		let notices: StoreOf<NoticeScreenFeature>

		init() {
			let clock = TestClock<Duration>()
			self.clock = clock
			owned = Store(initialState: OwnedScreenFeature.State(name: "Personal")) {
				OwnedScreenFeature()
			} withDependencies: {
				$0.uuid = .incrementing
				$0.continuousClock = clock
				$0.presentationClock = AnyClock(clock)
			}
			notices = Store(initialState: NoticeScreenFeature.State(name: "Personal")) {
				NoticeScreenFeature()
			} withDependencies: {
				$0.uuid = .incrementing
				$0.notices = .liveValue
				$0.continuousClock = clock
				$0.presentationClock = AnyClock(clock)
			}
		}

		var pages: some View {
			VStack {
				OwnedLibraryPage(screen: owned)
				NoticeLibraryPage(screen: notices)
			}
		}

		func enter() {
			owned.send(.enter)
			notices.send(.enter)
		}

		func leave() {
			owned.send(.leave)
			notices.send(.leave)
		}
	}

	@Test func libraryPagesAdvanceOnlyTheChosenRowAndRestoreTheInterruptedHeader() async throws {
		let pair = Libraries()
		let owned = pair.owned.scope(state: \.workspace.library, action: \.workspace.library)
		let notices = pair.notices.scope(state: \.workspace.library, action: \.workspace.library)
		let file = "Field notes.pdf", other = "Trail map.pdf"
		pair.enter()
		defer { pair.leave() }

		try await withWindow(pair.pages) { _ in
			for id in [file, file, other] {
				owned.send(.downloads(.rows(.element(id: id, action: .checkFile))))
				notices.send(.downloads(.rows(.element(id: id, action: .checkFile))))
			}
			try await eventually {
				owned.downloads.rows.map(\.message) == [1, 1] &&
				notices.downloads.rows.map(\.message) == [.fileChecked(file: file, number: 1), .fileChecked(file: other, number: 1)]
			}
			for queue in [pair.owned.queue, pair.notices.queue] {
				#expect(queue.pending.map(\.intent) == [.fileChecked(file: file, number: 2)])
			}
			let slot = WorkspaceNotice.row(file)
			let first = try #require(pair.owned.queue.activeInline[slot]?.id)
			let second = try #require(pair.notices.queue.activeInline[slot]?.id)
			pair.owned.send(.queue(.finished(first)))
			pair.notices.send(.queue(.finished(second)))
			try await eventually {
				owned.downloads.rows.map(\.message) == [2, 1] &&
				notices.downloads.rows.map(\.message) == [.fileChecked(file: file, number: 2), .fileChecked(file: other, number: 1)]
			}

			owned.send(.connectionToggled)
			notices.send(.connectionToggled)
			try await eventually { owned.header == .offline && notices.header == .offline }
			owned.send(.urgentUpdate)
			notices.send(.urgentUpdate)
			try await eventually { owned.header == .urgentUpdate && notices.header == .urgentUpdate }
			let header = WorkspaceNotice.header
			let ownedUpdate = try #require(pair.owned.queue.activeInline[header]?.id)
			let noticeUpdate = try #require(pair.notices.queue.activeInline[header]?.id)
			pair.owned.send(.queue(.finished(ownedUpdate)))
			pair.notices.send(.queue(.finished(noticeUpdate)))
			try await eventually { owned.header == .offline && notices.header == .offline }
			owned.send(.connectionToggled)
			notices.send(.connectionToggled)
			try await eventually { owned.header == nil && notices.header == nil }
			#expect(pair.owned.queue.pending.isEmpty && pair.notices.queue.pending.isEmpty)
		}
	}

	@Test func libraryPagesRouteRetryToTheSecondFileAndPresentLiveHistoryAfterTheToast() async throws {
		let pair = Libraries()
		let owned = pair.owned.scope(state: \.workspace.library, action: \.workspace.library)
		let notices = pair.notices.scope(state: \.workspace.library, action: \.workspace.library)
		let file = "Field notes.pdf", other = "Trail map.pdf"
		pair.enter()
		defer { pair.leave() }

		try await withWindow(pair.pages) { _ in
			for id in [file, other] {
				owned.send(.downloads(.rows(.element(id: id, action: .failed))))
				notices.send(.downloads(.rows(.element(id: id, action: .failed))))
				try await eventually { pair.notices.history.last?.message == "\(id) failed" }
			}
			owned.send(.showHistory)
			notices.send(.showHistory)
			try await eventually {
				[pair.owned.queue, pair.notices.queue].allSatisfy {
					$0.displayedToasts.count == 1 && $0.pending.map(\.intent) == [.downloadFailed(file: other), .activityHistory]
				}
			}
			await pair.clock.advance(by: OwnedScreenFeature.Queue.toastDuration)
			try await eventually {
				[pair.owned.queue, pair.notices.queue].allSatisfy {
					$0.displayedToasts.count == 1 && $0.activeToasts[.bottom]?.intent == .downloadFailed(file: other)
				}
			}
			let ownedID = try #require(pair.owned.queue.activeToasts[.bottom]?.id)
			let noticeID = try #require(pair.notices.queue.activeToasts[.bottom]?.id)
			owned.send(.downloads(.rows(.element(id: other, action: .failure(.presented(id: ownedID, .retryTapped))))))
			pair.notices.send(.retry(noticeID))
			try await eventually {
				owned.downloads.rows.map(\.retries) == [0, 1] && notices.downloads.rows.map(\.retries) == [0, 1] &&
				[pair.owned.queue, pair.notices.queue].allSatisfy { $0.activeModal?.intent == .activityHistory }
			}
			#expect(owned.historyTitle == "Activity history")
			#expect(owned.downloads.history.map(\.message) == ["\(file) failed", "\(other) failed", "Retried \(other)"])
			#expect(pair.notices.history.map(\.message) == owned.downloads.history.map(\.message))
		}
	}

	@Test func bothLibrariesDropPendingAndDelayedWorkOnReentry() async throws {
		let pair = Libraries()
		let owned = pair.owned.scope(state: \.workspace.library.downloads, action: \.workspace.library.downloads)
		let notices = pair.notices.scope(state: \.workspace.library.downloads, action: \.workspace.library.downloads)
		let file = "Field notes.pdf"
		pair.enter()
		defer { pair.leave() }
		try await withWindow(pair.pages) { _ in
			for _ in 0..<2 {
				owned.send(.rows(.element(id: file, action: .checkFile)))
				notices.send(.rows(.element(id: file, action: .checkFile)))
			}
			try await eventually {
				[pair.owned.queue, pair.notices.queue].allSatisfy { $0.inlineGrants.count == 1 && $0.pending.count == 1 }
			}
			let ownedDelay = owned.send(.rows(.element(id: file, action: .delayedFailure)))
			let noticeDelay = notices.send(.rows(.element(id: file, action: .delayedFailure)))
			await pair.clock.advance()
			pair.leave()
			pair.enter()
			await pair.clock.advance(by: .seconds(3))
			await ownedDelay.finish()
			await noticeDelay.finish()
			#expect(!owned.rows[0].$message.hasRequest && notices.rows[0].message == nil)
			#expect(owned.history.isEmpty && pair.notices.history.isEmpty)
			#expect(pair.owned.queue.events.isEmpty && pair.notices.queue.events.isEmpty)
			owned.send(.rows(.element(id: file, action: .checkFile)))
			notices.send(.rows(.element(id: file, action: .checkFile)))
			try await eventually { owned.rows[0].message == 3 && notices.rows[0].message == .fileChecked(file: file, number: 3) }
		}
	}
}
