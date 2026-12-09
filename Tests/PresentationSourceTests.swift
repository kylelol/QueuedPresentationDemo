import ComposableArchitecture
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct PresentationSourceTests {
	@Test func singleAndBatchCaptureTheCallingLineWithoutAView() throws {
		let clock = TestClock()
		let queue = Store(initialState: PresentationQueueFeature.State()) { PresentationQueueFeature() } withDependencies: {
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
			$0.uuid = .incrementing
		}
		let singleLine: UInt = #line + 1
		queue.send(.command(.request(.playerDetails)))
		let first = try #require(queue.pending.first)
		#expect(queue.activeModal == nil)
		#expect(first.source.fileID == #fileID && first.source.line == singleLine)
		let batchLine: UInt = #line + 1
		queue.send(.command(.submit([.messagePinned, .chatSynced])))
		#expect(queue.pending.count == 3)
		for request in queue.pending.dropFirst() {
			#expect(request.source.fileID == #fileID && request.source.line == batchLine)
		}
		queue.send(.presentersChanged(Set(queue.pending.map(\.id))))
		#expect(queue.activeModal == first)
		queue.send(.finished(first.id))
		#expect(queue.events.last?.source.line == batchLine)
		#expect(queue.events.allSatisfy { $0.modifierSite == nil })
	}

	@Test func promotionAndCoalescingIdentifyTheirOwnSendersAndPreserveTheOriginalRequester() throws {
		let stream = makeStore()
		stream.send(.chat(.disconnected))
		stream.reportVisiblePresenters()
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		let waiting = try #require(stream.queue.pending.first)
		#expect(waiting.source.fileID.hasSuffix("/PlayerFeature.swift"))
		let duplicateLine: UInt = #line + 1
		stream.send(.queue(.command(.request(.playerDetails))))
		let duplicate = try #require(stream.queue.events.last)
		#expect(duplicate.phase == .coalesced && duplicate.source.fileID == #fileID && duplicate.source.line == duplicateLine)
		stream.send(.player(.attentionRequired))
		let promoted = try #require(stream.queue.events.last)
		#expect(promoted.phase == .escalated && promoted.source.fileID == waiting.source.fileID)
		#expect(promoted.source.line != waiting.source.line)
		#expect(promoted.request.id == waiting.id && promoted.request.source == waiting.source)
		let alert = try #require(stream.queue.activeModal)
		stream.send(.queue(.finished(alert.id)))
		#expect(stream.queue.activeModal?.source == waiting.source && stream.queue.events.last?.source == waiting.source)
	}

	@Test func delayedPlayerActionAndIndependentChatEventKeepTheirOwnRequestSites() async throws {
		let clock = TestClock()
		let stream = makeStore(clock: clock)
		stream.send(.demo(.delayedAttention))
		stream.send(.chat(.syncCompleted))
		stream.reportVisiblePresenters()
		let sync = try #require(stream.queue.outstanding(.chatSynced))
		#expect(sync.source.fileID.hasSuffix("/ChatFeature.swift"))
		await clock.advance(by: .seconds(5))
		#expect(stream.queue.pending.first?.intent == .playerNeedsAttention)
		stream.reportVisiblePresenters()
		let sheet = try #require(stream.queue.activeModal)
		#expect(sheet.source.fileID.hasSuffix("/PlayerFeature.swift"))
		#expect(stream.queue.events.first { $0.phase == .cancelled }?.source == sync.source)
	}

	@Test func modifierReportsAreScopedToAnActiveGrantAndDeduplicatedAcrossRemounts() throws {
		let stream = makeStore()
		stream.send(.player(.openDetails))
		stream.reportVisiblePresenters()
		stream.send(.chat(.syncCompleted))
		stream.reportVisiblePresenters()
		let sheet = try #require(stream.queue.activeModal)
		let pendingToast = try #require(stream.queue.pending.first)
		let site = PresentationSource()
		stream.send(.queue(.presenterAttached(pendingToast.id, at: site)))
		stream.send(.queue(.presenterAttached(sheet.id, at: site)))
		stream.send(.queue(.presenterAttached(sheet.id, at: site)))
		stream.send(.queue(.finished(sheet.id)))
		stream.send(.queue(.presenterAttached(sheet.id, at: site)))
		let attachments = stream.queue.events.filter { $0.phase == .presenterAttached }
		#expect(attachments.count == 1)
		let attached = try #require(attachments.first)
		#expect(attached.request.id == sheet.id && attached.source == sheet.source && attached.modifierSite == site)
		#expect(stream.queue.activeToasts[.top] == pendingToast)
	}

	private func makeStore(clock: TestClock<Duration> = TestClock()) -> StoreOf<StreamFeature> {
		Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
			$0.uuid = .incrementing
		}
	}
}
