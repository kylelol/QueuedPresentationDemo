import ComposableArchitecture
import SwiftUI

/// A renderer can report a gesture for this turn. Only the queue can change the slot.
struct PresentedNotice: Identifiable {
	fileprivate let grant: NoticeGrant
	fileprivate let report: (NoticeQueue.SlotEvent) -> Void

	var id: UUID { grant.turn.id }
	var value: WorkspaceNotice { grant.value }

	func send(_ response: WorkspaceNotice.Response) {
		report(.interaction(grant.turn, response))
	}

	func appeared(fileID: String = #fileID, line: UInt = #line) {
		report(.appeared(grant.turn, .init(fileID: fileID, line: line)))
	}

	func exitCompleted() {
		report(.exitCompleted(grant.turn))
	}
}

extension Store where State: ObservableState, Action: NoticeSlotAction {
	@MainActor func presented(_ key: KeyPath<State, NoticeSlot>) -> PresentedNotice? {
		guard let grant = state[keyPath: key].grant else { return nil }
		return PresentedNotice(grant: grant) { [self] event in send(.notice(event)) }
	}
}

extension View {
	/// Attach to the stable location, so the queue knows it is available even when empty.
	func noticeSlot<State: ObservableState, Action: NoticeSlotAction>(
		_ store: Store<State, Action>, _ key: KeyPath<State, NoticeSlot>
	) -> some View {
		modifier(NoticeMount(kind: store.state[keyPath: key].kind) { event in
			store.send(.notice(event))
		})
	}
}

private struct NoticeMount: ViewModifier {
	let kind: QueuedPresentationKind
	let report: (NoticeQueue.SlotEvent) -> Void
	@State private var token = UUID()

	func body(content: Content) -> some View {
		content
			.onAppear { report(.mounted(kind, token)) }
			.onDisappear { report(.unmounted(kind, token)) }
	}
}
