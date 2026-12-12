import ComposableArchitecture
import SwiftUI

// A slot advertises each waiting ID while its view is mounted. Only the granted request
// carries a renderable value. This lets the existing SwiftUI modifiers serve either PoC.
private extension Store where State == NoticeScreenFeature.State, Action == NoticeScreenFeature.Action {
	@MainActor func slot(
		_ kind: QueuedPresentationKind,
		active: @escaping (NoticeScreenFeature.Queue.State) -> NoticeScreenFeature.Queue.Request?
	) -> QueuedPresentationScope<NoticeScreenFeature.Queue.Request, Never> {
		QueuedPresentationScope(entries: { [self] in
			let queue = state.queue
			var entries = queue.pending.filter { $0.kind == kind }
				.map { QueuedDestination<NoticeScreenFeature.Queue.Request>(id: $0.id, value: nil) }
			if let active = active(queue), active.kind == kind {
				entries.append(.init(id: active.id, value: active))
			}
			return entries
		}, store: { _ in nil })
	}
}

/// The screen registers its standard components once. Each advertises pending and granted
/// occurrences while mounted so the shared scheduler can skip an unavailable slot.
struct NoticeSlots: ViewModifier {
	let store: StoreOf<NoticeScreenFeature>
	private var queue: StoreOf<NoticeScreenFeature.Queue> { store.scope(state: \.queue, action: \.queue) }

	func body(content: Content) -> some View {
		content
			.toast(item: store.slot(.toast(.bottom)) { $0.activeToasts[.bottom] }) { request, dismiss in
				DownloadFailureToast(title: request.intent.title, retry: { store.send(.retry(request.id)) }, dismiss: dismiss)
			}
			.overlayAlert(item: store.slot(.overlayAlert, active: \.activeModal)) { request, dismiss in
				ActivityHistoryCard(title: request.intent.title, history: store.history, dismiss: dismiss)
			}
			.queuedPresentationHost(queue, isSelected: store.visitID != nil)
	}
}
