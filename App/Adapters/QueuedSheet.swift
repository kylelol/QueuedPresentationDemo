import ComposableArchitecture
import SwiftUI

extension View {
	func queuedSheet<State: ObservableState & Identifiable, Action, Sheet: View>(
		item: Binding<Store<State, Action>?>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Store<State, Action>) -> Sheet
	) -> some View where State.ID == UUID {
		// Store identity is an object ID. The queue grant uses the destination state's UUID.
		let destination = item.wrappedValue.map { SheetStore(id: $0.state.id, store: $0) }
		return registerQueuedViews(destination.map { [$0] } ?? [], fileID: fileID, line: line) { destination, queue, grant in
			SheetPresenter(queue: queue, grant: grant, onNativeDismiss: {
				if item.wrappedValue?.state.id == grant.id { item.wrappedValue = nil }
			}) {
				if destination.store.state.id == grant.id {
					content(destination.store)
						.disabled(item.wrappedValue?.state.id != grant.id || queue.dismissingModalID == grant.id)
				}
			}
		}
	}

	func queuedSheet<Item: Identifiable, Sheet: View>(
		item: Item?, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Item) -> Sheet
	) -> some View where Item.ID == UUID {
		registerQueuedViews(item.map { [$0] } ?? [], fileID: fileID, line: line) { item, queue, grant in
			SheetPresenter(queue: queue, grant: grant) { content(item) }
		}
	}
}

private struct SheetStore<State, Action>: Identifiable {
	let id: UUID
	let store: Store<State, Action>
}

private struct SheetPresenter<Sheet: View>: View {
	let queue: StoreOf<PresentationQueueFeature>
	let grant: PresentationQueueFeature.Request
	var onNativeDismiss: () -> Void = {}
	@ViewBuilder let content: () -> Sheet

	var body: some View {
		let item = Binding<PresentationQueueFeature.Request?>(
			get: { queue.activeModal?.id == grant.id && queue.dismissingModalID != grant.id ? grant : nil },
			set: { if $0 == nil { queue.send(.dismissModal(grant.id)) } }
		)
		Color.clear
			.allowsHitTesting(false)
			.sheet(item: item, onDismiss: didDismiss) { _ in content() }
			.onAppear {
				if queue.dismissingModalID == grant.id {
					queue.send(.finished(grant.id))
				} else {
					queue.send(.modalPresenterMounted(grant.id))
				}
			}
	}

	private func didDismiss() {
		guard queue.activeModal?.id == grant.id else { return }
		if queue.modalDismissal == nil { queue.send(.dismissModal(grant.id)) }
		if queue.modalDismissal == .native { onNativeDismiss() }
		queue.send(.finished(grant.id))
	}
}
