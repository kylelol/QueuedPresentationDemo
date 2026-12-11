import ComposableArchitecture
import SwiftUI

struct QueuedDestination<Value>: Identifiable {
	let id: UUID
	let value: Value?
}

/// Read pending IDs on mount. Only sheets need to create a child store to render a grant.
struct QueuedPresentationScope<Destination, Action> {
	let entries: @MainActor () -> [QueuedDestination<Destination>]
	let store: @MainActor (UUID) -> Store<Destination, Action>?

	@MainActor
	func sheetStores() -> [QueuedDestination<Store<Destination, Action>>] {
		entries().map { entry in
			QueuedDestination(id: entry.id, value: entry.value == nil ? nil : store(entry.id))
		}
	}
}

extension SwiftUI.Bindable {
	@MainActor
	func scope<Parent: ObservableState, ParentAction: CasePathable, Input, Destination, Action>(
		_ storage: KeyPath<Parent, QueuedPresentationState<Input, Destination>>,
		action route: CaseKeyPath<ParentAction, QueuedPresentationAction<Action>>
	) -> QueuedPresentationScope<Destination, Action> where Value == Store<Parent, ParentAction> {
		let parent = wrappedValue
		return QueuedPresentationScope(
			entries: {
				parent.state[keyPath: storage].entries.map { QueuedDestination(id: $0.id, value: $0.destination) }
			},
			store: { id in
				parent.scope(storage.appending(path: \.[active: id]), action: route.appending(path: \.[id: id]))
			}
		)
	}
}

extension View {
	func registerQueuedPresentation<Value, Presented: View>(
		_ entries: @escaping @MainActor () -> [QueuedDestination<Value>], fileID: String, line: UInt,
		@ViewBuilder render: @escaping (Value, PresentationGrant) -> Presented
	) -> some View {
		modifier(ScopedPresenter(entries: entries, fileID: fileID, line: line, render: render))
	}
}

private struct ScopedPresenter<Value, Presented: View>: ViewModifier {
	let entries: @MainActor () -> [QueuedDestination<Value>]
	let fileID: String
	let line: UInt
	let render: (Value, PresentationGrant) -> Presented

	func body(content: Content) -> some View {
		content.registerQueuedViews(entries(), canRender: { $0.value != nil }, fileID: fileID, line: line) { entry, grant in
			if let value = entry.value { render(value, grant) }
		}
	}
}
