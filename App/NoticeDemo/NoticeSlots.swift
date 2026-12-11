import ComposableArchitecture
import SwiftUI

// A slot advertises each waiting ID while its view is mounted. Only the granted request
// carries a renderable value. This lets the existing SwiftUI modifiers serve either PoC.
private extension Store where State == NoticeScreenFeature.State, Action == NoticeScreenFeature.Action {
	@MainActor func slot(_ kind: QueuedPresentationKind) -> QueuedPresentationScope<NoticeScreenFeature.Queue.Request, Never> {
		QueuedPresentationScope(entries: { [self] in
			let queue = state.queue
			let active: NoticeScreenFeature.Queue.Request?
			switch kind {
			case let .toast(edge): active = queue.activeToasts[edge]
			case let .inline(name): active = queue.inlineGrants[name]?.request
			case .sheet, .alert, .overlayAlert: active = queue.activeModal
			}
			var entries = queue.pending.filter { $0.kind == kind }
				.map { QueuedDestination<NoticeScreenFeature.Queue.Request>(id: $0.id, value: nil) }
			if let active, active.kind == kind {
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
			.toast(item: store.slot(.toast(.bottom))) { request, dismiss in
				HStack(spacing: 12) {
					Image(systemName: "arrow.down.circle").foregroundStyle(.orange)
					Text(request.intent.title).font(.subheadline.weight(.semibold))
					Button("Retry") { store.send(.retry(request.id)) }
						.buttonStyle(.borderedProminent)
					Button("Dismiss", systemImage: "xmark", action: dismiss)
						.labelStyle(.iconOnly)
				}
				.padding(12)
				.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
				.shadow(radius: 4, y: 2)
			}
			.overlayAlert(item: store.slot(.overlayAlert)) { _, dismiss in
				ActivityHistoryCard(store: store, dismiss: dismiss)
			}
			.queuedPresentationHost(queue, isSelected: store.visitID != nil)
	}
}

/// Inline layout belongs to the header. The shared adapter supplies grant-specific callbacks.
struct WorkspaceHeader: View {
	let store: StoreOf<NoticeScreenFeature>

	var body: some View {
		Label(store.name, systemImage: "books.vertical")
			.font(.headline)
			.queuedInline(item: store.slot(.inline(WorkspaceNotice.header))) { title, item in
				VStack(alignment: .leading, spacing: 10) {
					title
					if let item {
						HStack {
							Label(item.value.intent.title, systemImage: item.value.intent == .offline ? "wifi.slash" : "bell.badge")
							Spacer()
							if item.value.intent == .urgentUpdate { Button("Got it", action: item.dismiss) }
						}
						.font(.subheadline)
					}
				}
			}
	}
}

private struct ActivityHistoryCard: View {
	let store: StoreOf<NoticeScreenFeature>
	let dismiss: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text("Activity history").font(.title2.bold())
			if store.history.isEmpty {
				Text("No download activity in this workspace yet.").foregroundStyle(.secondary)
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: 12) {
						ForEach(store.history.reversed()) { activity in
							Text(activity.message).frame(maxWidth: .infinity, alignment: .leading)
						}
					}
				}
				.frame(maxHeight: 220)
			}
			Button("Close history", action: dismiss).buttonStyle(.borderedProminent)
		}
		.padding(22)
		.frame(maxWidth: 440, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
	}
}
