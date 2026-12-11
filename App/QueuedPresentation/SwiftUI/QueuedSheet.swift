import ComposableArchitecture
import SwiftUI

/// Reads the pending IDs and their granted stores when SwiftUI evaluates the presenter.
struct QueuedSheetScope<Destination, Action> {
	fileprivate let destinations: @MainActor () -> [SheetDestination<Destination, Action>]
}

extension SwiftUI.Bindable {
	@MainActor
	func scope<Parent: ObservableState, ParentAction: CasePathable, Input, Destination, Action>(
		_ storage: KeyPath<Parent, QueuedPresentationState<Input, Destination>>,
		action route: CaseKeyPath<ParentAction, QueuedPresentationAction<Action>>
	) -> QueuedSheetScope<Destination, Action> where Value == Store<Parent, ParentAction> {
		let store = wrappedValue
		return QueuedSheetScope {
			store.state[keyPath: storage].entries.map { entry in
				let id = entry.id
				let child: Store<Destination, Action>? = store.scope(
					storage.appending(path: \.[active: id]), action: route.appending(path: \.[id: id])
				)
				return SheetDestination(id: id, store: child)
			}
		}
	}
}

extension View {
	func sheet<Destination, Action, Sheet: View>(
		item: QueuedSheetScope<Destination, Action>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Store<Destination, Action>) -> Sheet
	) -> some View {
		modifier(QueuedStoreSheet(item: item, fileID: fileID, line: line, sheet: content))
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

private struct QueuedStoreSheet<Destination, Action, Sheet: View>: ViewModifier {
	let item: QueuedSheetScope<Destination, Action>
	let fileID: String
	let line: UInt
	@ViewBuilder let sheet: (Store<Destination, Action>) -> Sheet

	func body(content: Content) -> some View {
		content.registerQueuedViews(item.destinations(), canRender: { $0.store != nil }, fileID: fileID, line: line) { item, grant in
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
