import ComposableArchitecture
import SwiftUI

extension View {
	func queuedSheet<Parent: ObservableState, ParentAction: CasePathable, Input, Destination, Action, Sheet: View>(
		store: Store<Parent, ParentAction>,
		state storage: KeyPath<Parent, QueuedPresentationState<Input, Destination>>,
		action route: CaseKeyPath<ParentAction, QueuedPresentationAction<Action>>,
		fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Store<Destination, Action>) -> Sheet
	) -> some View {
		modifier(QueuedStoreSheet(store: store, storage: storage, route: route, fileID: fileID, line: line, sheet: content))
	}

	func queuedSheet<Item: Identifiable, Sheet: View>(
		item: Item?, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Item) -> Sheet
	) -> some View where Item.ID == UUID {
		registerQueuedView(item, fileID: fileID, line: line) { item, grant in
			SheetPresenter(grant: grant) { content(item) }
		}
	}
}

private struct QueuedStoreSheet<Parent: ObservableState, ParentAction: CasePathable, Input, Destination, Action, Sheet: View>: ViewModifier {
	let store: Store<Parent, ParentAction>
	let storage: KeyPath<Parent, QueuedPresentationState<Input, Destination>>
	let route: CaseKeyPath<ParentAction, QueuedPresentationAction<Action>>
	let fileID: String
	let line: UInt
	@ViewBuilder let sheet: (Store<Destination, Action>) -> Sheet

	func body(content: Content) -> some View {
		let items = store.state[keyPath: storage].entries.map { entry in
			let id = entry.id
			let child: Store<Destination, Action>? = store.scope(
				storage.appending(path: \.[active: id]), action: route.appending(path: \.[id: id])
			)
			return SheetDestination(id: id, store: child)
		}
		return content.registerQueuedViews(items, canRender: { $0.store != nil }, fileID: fileID, line: line) { item, grant in
			if let child = item.store {
				SheetPresenter(grant: grant) { sheet(child).disabled(grant.dismissal() != nil) }
			}
		}
	}
}

private struct SheetDestination<State, Action>: Identifiable {
	let id: UUID
	let store: Store<State, Action>?
}

private struct SheetPresenter<Sheet: View>: View {
	let grant: PresentationGrant
	@ViewBuilder let content: () -> Sheet

	var body: some View {
		Color.clear
			.allowsHitTesting(false)
			.sheet(item: grant.nativeItem(grant), onDismiss: didDismiss) { _ in content().onAppear(perform: grant.appear) }
			.onAppear {
				if grant.dismissal() != nil {
					grant.finish()
				} else {
					grant.mount()
				}
			}
	}

	private func didDismiss() {
		guard grant.isActive() else { return }
		if grant.dismissal() == nil { grant.dismiss() }
		grant.finish()
	}
}
