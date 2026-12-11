import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct InlineQueueTests {
	private enum Intent: QueuedPresentationIntent {
		case offline, normal(Int), urgent(Int), sidebar, toast, sheet
		var title: String { String(describing: self) }
		var kind: QueuedPresentationKind {
			switch self {
			case .offline, .normal, .urgent: .inline("header")
			case .sidebar: .inline("sidebar")
			case .toast: .toast(.bottom)
			case .sheet: .sheet
			}
		}
		var priority: QueuedPresentationPriority {
			if case .urgent = self { return .high }
			return .normal
		}
		var expiresWhilePending: Bool { self != .offline }
	}
	private typealias Queue = PresentationQueueFeature<Intent>

	private func store(clock: TestClock<Duration> = TestClock()) -> StoreOf<Queue> {
		Store(initialState: Queue.State()) { Queue() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(clock)
		}
	}

	/// Advertise mounting explicitly so we can verify which requests compete before and after it.
	private func request(_ intent: Intent, in queue: StoreOf<Queue>) throws -> UUID {
		queue.send(.command(.request(intent)))
		return try #require(queue.pending.first { $0.intent == intent }?.id)
	}

	@Test func urgentRequestsPreemptOnlyTheirOwnSlotAndRestoreOriginalFIFO() throws {
		let queue = store()
		let offline = try request(.offline, in: queue)
		let sidebar = try request(.sidebar, in: queue)
		let toast = try request(.toast, in: queue)
		queue.send(.presentersChanged([offline, sidebar, toast]))
		let firstTurn = try #require(queue.state.inlineGrantID(for: offline))
		let site = PresentationSource()
		queue.send(.inlineAppeared(id: offline, grantID: firstTurn, site: site))
		queue.send(.inlineAppeared(id: offline, grantID: firstTurn, site: site))
		#expect(queue.events.filter { $0.request.id == offline && $0.phase == .appeared }.count == 1)

		let later = try request(.normal(1), in: queue)
		let firstUrgent = try request(.urgent(1), in: queue)
		let secondUrgent = try request(.urgent(2), in: queue)
		queue.send(.presentersChanged([offline, sidebar, toast, later]))
		#expect(queue.state.inlineGrantID(for: offline) == firstTurn)
		queue.send(.presentersChanged([offline, sidebar, toast, later, firstUrgent, secondUrgent]))
		#expect(queue.activeInline["header"]?.id == firstUrgent)
		#expect(queue.pending.map(\.id) == [offline, later, secondUrgent])
		#expect(queue.activeInline["sidebar"]?.id == sidebar && queue.activeToasts[.bottom]?.id == toast)

		queue.send(.finished(firstUrgent))
		#expect(queue.activeInline["header"]?.id == secondUrgent)
		queue.send(.finished(secondUrgent))
		let nextTurn = try #require(queue.state.inlineGrantID(for: offline))
		#expect(nextTurn != firstTurn)
		queue.send(.inlineAppeared(id: offline, grantID: firstTurn, site: site))
		#expect(queue.events.filter { $0.request.id == offline && $0.phase == .appeared }.count == 1)
		queue.send(.inlineAppeared(id: offline, grantID: nextTurn, site: site))
		#expect(queue.events.filter { $0.request.id == offline && $0.phase == .presenterAttached && $0.modifierSite == site }.count == 2)
		queue.send(.command(.withdraw(.offline)))
		#expect(queue.activeInline["header"]?.id == later)
	}

	@Test func mountedInlineCanBeGrantedDuringASheetAndDoesNotDelayTheNextModal() throws {
		let queue = store()
		let sheet = try request(.sheet, in: queue)
		queue.send(.presentersChanged([sheet]))
		queue.send(.modalPresenterMounted(sheet))
		let header = try request(.offline, in: queue)
		queue.send(.presentersChanged([sheet, header]))
		#expect(queue.activeModal?.id == sheet && queue.activeInline["header"]?.id == header)
		queue.send(.finished(sheet))
		let nextSheet = try request(.sheet, in: queue)
		queue.send(.presentersChanged([header, nextSheet]))
		#expect(queue.activeInline["header"]?.id == header && queue.activeModal?.id == nextSheet)
	}

	@Test func unmountedConditionStaysEligibleWhileTransientRequestExpires() async throws {
		let clock = TestClock()
		let queue = store(clock: clock)
		let offline = try request(.offline, in: queue)
		let urgent = try request(.urgent(1), in: queue)
		queue.send(.presentersChanged([urgent]))
		#expect(queue.activeInline["header"]?.id == urgent)
		queue.send(.presentersChanged([]))
		#expect(queue.pending.map(\.id) == [offline, urgent])
		await clock.advance(by: .seconds(61))
		queue.send(.presentersChanged([offline, urgent]))
		#expect(queue.events.contains { $0.request.id == urgent && $0.phase == .expired })
		#expect(queue.activeInline["header"]?.id == offline)
		#expect(queue.deadlines[offline] == nil && queue.pending.isEmpty)
	}
}
