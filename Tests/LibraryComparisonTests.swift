import ComposableArchitecture
import SwiftUI
import Testing
@testable import QueuedPresentationDemo

// Mount the actual pages with separate stores. Each queue must discover its own presenters.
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

		func run(_ example: LibraryExample) {
			owned.send(.workspace(.library(.example(example))))
			notices.send(.workspace(.library(.example(example))))
		}

		var queues: [OwnedScreenFeature.Queue.State] { [owned.queue, notices.queue] }
	}

	@Test func noticeCenterReportsEveryPresenterAcrossRepeatedBurstsBeforeAnyToastTimesOut() async throws {
		let pair = Libraries()
		let screen = pair.notices
		screen.send(.enter)
		defer { screen.send(.leave) }

		try await withWindow(NoticeLibraryPage(screen: screen)) { host in
			try await eventually { host.viewIfLoaded?.window != nil }
			// Freeze the toast clock so a timeout can't hide a missed presenter update.
			for _ in 0..<10 {
				screen.send(.workspace(.library(.example(.threeAtOnce))))
				try await eventually {
					screen.queue.displayedToasts.count == 3 && screen.queue.pending.isEmpty
				}
				let toasts = screen.queue.activeToasts
				#expect(Set(toasts.keys) == [.top, .center, .bottom])
				#expect(toasts.values.allSatisfy { screen.queue.canPresent($0) })
				let workspace = screen.scope(state: \.workspace, action: \.workspace)
				workspace.presented(\.$top)?.send(.closeTapped)
				workspace.presented(\.$center)?.send(.closeTapped)
				workspace.presented(\.$bottom)?.send(.closeTapped)
				try await eventually { screen.grants.isEmpty && screen.queue.activeToasts.isEmpty }
			}
		}
	}

	@Test func downloadsSwapTheHintForTimedTipsAndReportUserDismissal() async throws {
		let pair = Libraries()
		let screen = pair.notices
		let downloads = screen.scope(state: \.workspace.library.downloads, action: \.workspace.library.downloads)
		screen.send(.enter)
		defer { screen.send(.leave) }
		try await withWindow(NoticeLibraryPage(screen: screen)) { _ in
			downloads.send(.queueTip)
			downloads.send(.queueTip)
			try await eventually {
				screen.queue.inlineGrants[WorkspaceNotice.tip]?.appeared == true && screen.queue.pending.count == 1
			}
			let first = try #require(downloads.presented(\.$tip))
			first.send(.doneTapped)
			try await eventually { downloads.lastTipOutcome == .ended(.dismissed) && downloads.tip == nil }
			await pair.clock.advance(by: .seconds(1))
			try await eventually { screen.queue.inlineGrants[WorkspaceNotice.tip]?.appeared == true }
			#expect(downloads.presented(\.$tip)?.id != first.id)
			await pair.clock.advance(by: .seconds(5))
			try await eventually { downloads.lastTipOutcome == .ended(.timedOut) && downloads.tip == nil }
			#expect(screen.queue.pending.isEmpty)
		}
	}

	@Test func threePositionsAppearTogetherAndTheSamePositionTakesTurns() async throws {
		let pair = Libraries()
		pair.enter()
		defer { pair.leave() }

		try await withWindow(pair.pages) { _ in
			pair.run(.threeAtOnce)
			try await eventually {
				pair.queues.allSatisfy { $0.displayedToasts.count == 3 && $0.pending.isEmpty }
			}
			for queue in pair.queues {
				for toast in LibraryToast.simultaneous {
					#expect(queue.activeToasts[toast.placement]?.intent == .exampleToast(toast))
				}
			}
			let centerA = try #require(pair.owned.queue.activeToasts[.center]?.id)
			let workspace = pair.notices.scope(state: \.workspace, action: \.workspace)
			pair.owned.send(.queue(.finished(centerA)))
			workspace.presented(\.$center)?.send(.swiped)
			try await eventually { pair.notices.queue.activeToasts[.center] == nil }
			#expect(pair.queues.allSatisfy { Set($0.activeToasts.keys) == [.top, .bottom] && $0.displayedToasts.count == 2 })
			await pair.clock.advance(by: OwnedScreenFeature.Queue.toastDuration)
			try await eventually { pair.queues.allSatisfy { $0.activeToasts.isEmpty } }

			pair.run(.threeInOrder)
			for (index, toast) in LibraryToast.sequential.enumerated() {
				let waiting = LibraryToast.sequential.dropFirst(index + 1).map(WorkspaceNotice.exampleToast)
				try await eventually {
					pair.queues.allSatisfy {
						$0.displayedToasts.count == 1 && $0.activeToasts[.bottom]?.intent == .exampleToast(toast)
							&& $0.pending.map(\.intent) == waiting
					}
				}
				await pair.clock.advance(by: OwnedScreenFeature.Queue.toastDuration)
			}
			try await eventually { pair.queues.allSatisfy { $0.displayedToasts.isEmpty && $0.pending.isEmpty } }
		}
	}

	// UIKit can present only one native sheet from the test window at a time.
	@Test(arguments: [true, false], [SheetPredecessor.toast, .history])
	func sheetWaitsForItsPredecessorAndReleasesOnNativeDismissal(featureOwned: Bool, first: SheetPredecessor) async throws {
		let pair = Libraries()
		let queue = featureOwned
			? pair.owned.scope(state: \.queue, action: \.queue)
			: pair.notices.scope(state: \.queue, action: \.queue)
		let page = featureOwned
			? AnyView(OwnedLibraryPage(screen: pair.owned))
			: AnyView(NoticeLibraryPage(screen: pair.notices))
		pair.enter()
		defer { pair.leave() }
		try await withWindow(page) { _ in
			if featureOwned {
				pair.owned.send(.workspace(.library(.example(.thenSheet(first)))))
			} else {
				pair.notices.send(.workspace(.library(.example(.thenSheet(first)))))
			}
			try await eventually {
				guard queue.pending.map(\.intent) == [.exampleSheet(after: first)] else { return false }
				switch first {
				case .toast: return queue.displayedToasts.count == 1 && queue.activeModal == nil
				case .history: return queue.activeModal?.intent == .activityHistory && queue.events.contains { $0.phase == .appeared }
				}
			}
			let sheetID = try #require(queue.pending.first?.id)
			#expect(queue.mountedModalID == nil && pair.owned.workspace.library.sheet == nil)
			switch first {
			case .toast:
				await pair.clock.advance(by: OwnedScreenFeature.Queue.toastDuration)
			case .history:
				let id = try #require(queue.activeModal?.id)
				if featureOwned {
					queue.send(.dismissModal(id))
				} else {
					pair.notices.scope(state: \.workspace, action: \.workspace).presented(\.$history)?.send(.closeTapped)
				}
			}
			try await eventually {
				queue.mountedModalID == sheetID && queue.events.contains { $0.request.id == sheetID && $0.phase == .appeared }
			}
			#expect(queue.pending.isEmpty && queue.activeToasts.isEmpty)
			if featureOwned {
				#expect(pair.owned.workspace.library.sheet?.after == first)
				pair.owned.send(.workspace(.library(.sheet(.presented(id: sheetID, .done)))))
			} else {
				pair.notices.scope(state: \.workspace, action: \.workspace).presented(\.$sheet)?.send(.doneTapped)
			}
			try await eventually { queue.activeModal == nil && queue.mountedModalID == nil }
			#expect(queue.events.filter { $0.request.id == sheetID && $0.phase == .finished }.count == 1)
			#expect(!pair.owned.workspace.library.$sheet.hasRequest)
		}
	}

	@Test func returningBeforeSheetDismissalFinishesStartsANewEmptyVisit() async throws {
		let pair = Libraries()
		pair.enter()
		defer { pair.leave() }
		pair.run(.thenSheet(.toast))
		pair.run(.threeInOrder)
		try await eventually { pair.queues.allSatisfy { $0.pending.count == 5 } }

		let ownedQueue = pair.owned.scope(state: \.queue, action: \.queue)
		let noticeQueue = pair.notices.scope(state: \.queue, action: \.queue)
		for queue in [ownedQueue, noticeQueue] {
			queue.send(.presentersChanged(Set(queue.pending.map(\.id))))
			let toast = try #require(queue.activeToasts[.bottom]?.id)
			queue.send(.finished(toast))
			let sheet = try #require(queue.activeModal?.id)
			queue.send(.modalPresenterMounted(sheet))
		}

		pair.leave()
		pair.enter()
		for queue in [ownedQueue, noticeQueue] {
			let id = try #require(queue.mountedModalID)
			#expect(queue.visibility == .awaitingDismissal && queue.dismissingModalID == id)
			queue.send(.finished(id))
		}
		try await eventually {
			pair.queues.allSatisfy { $0.visibility == .selected && $0.pending.isEmpty && $0.events.isEmpty }
		}
		#expect(!pair.owned.workspace.library.$sheet.hasRequest)
		#expect(!pair.owned.workspace.library.$toast.hasRequest)
		pair.run(.threeAtOnce)
		try await eventually { pair.queues.allSatisfy { $0.pending.count == 3 } }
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
			try await eventually { pair.notices.queue.inlineGrants[slot]?.appeared == true }
			let rows: [StoreOf<NoticeDownloadRow>] = Array(notices.scope(state: \.downloads.rows, action: \.downloads.rows))
			pair.owned.send(.queue(.finished(first)))
			rows.first { $0.state.id == file }?.presented(\.$message)?.send(.doneTapped)
			try await eventually {
				pair.notices.queue.inlineGrants[slot]?.appeared == true &&
				owned.downloads.rows.map(\.message) == [2, 1] &&
				notices.downloads.rows.map(\.message) == [.fileChecked(file: file, number: 2), .fileChecked(file: other, number: 1)]
			}

			owned.send(.connectionToggled)
			notices.send(.connectionToggled)
			try await eventually {
				owned.header == .offline && notices.header == .offline &&
				pair.notices.queue.inlineGrants[WorkspaceNotice.header]?.appeared == true
			}
			owned.send(.urgentUpdate)
			notices.send(.urgentUpdate)
			try await eventually { owned.header == .urgentUpdate && notices.header == .urgentUpdate }
			let header = WorkspaceNotice.header
			let ownedUpdate = try #require(pair.owned.queue.activeInline[header]?.id)
			try await eventually { pair.notices.queue.inlineGrants[header]?.appeared == true }
			pair.owned.send(.queue(.finished(ownedUpdate)))
			notices.presented(\.$header)?.send(.acknowledged)
			try await eventually {
				owned.header == .offline && notices.header == .offline &&
				pair.notices.queue.inlineGrants[WorkspaceNotice.header]?.appeared == true
			}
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
			let workspace = pair.notices.scope(state: \.workspace, action: \.workspace)
			owned.send(.downloads(.rows(.element(id: other, action: .failure(.presented(id: ownedID, .retryTapped))))))
			workspace.presented(\.$bottom)?.send(.retryTapped)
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
