import ComposableArchitecture
import SwiftUI

// A slot advertises each waiting ID while its view is mounted. Only the granted request
// carries a renderable value. This lets the existing SwiftUI modifiers serve either PoC.
private extension Store where State == NoticeScreenFeature.State, Action == NoticeScreenFeature.Action {
	@MainActor func slot(
		matching matches: @escaping (QueuedPresentationKind) -> Bool
	) -> QueuedPresentationScope<NoticeScreenFeature.Queue.Request, Never> {
		QueuedPresentationScope(entries: { [self] in
			let queue = state.queue
			var entries = queue.pending.filter { matches($0.kind) }
				.map { QueuedDestination<NoticeScreenFeature.Queue.Request>(id: $0.id, value: nil) }
			for active in queue.activeToasts.values where matches(active.kind) {
				entries.append(.init(id: active.id, value: active))
			}
			if let active = queue.activeModal, matches(active.kind) {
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
			.toast(item: store.slot { if case .toast = $0 { true } else { false } }) { request, dismiss in
				if case .downloadFailed = request.intent {
					DownloadFailureToast(title: request.intent.title, retry: { store.send(.retry(request.id)) }, dismiss: dismiss)
				} else {
					ActivityToast(message: request.intent.title, dismiss: dismiss)
				}
			}
			.overlayAlert(item: store.slot { $0 == .overlayAlert }) { request, dismiss in
				ActivityHistoryCard(title: request.intent.title, history: store.history, dismiss: dismiss)
			}
			.sheet(item: store.slot { $0 == .sheet }) { request, dismiss in
				if case let .exampleSheet(after) = request.intent {
					SequenceSheet(after: after, done: dismiss)
				}
			}
			.queuedPresentationHost(queue, isSelected: queue.visibility != .offscreen)
	}
}
