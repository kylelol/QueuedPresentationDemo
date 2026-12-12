import ComposableArchitecture
import SwiftUI

extension View {
	/// A standard component can use the granted value and close the sheet without a child store.
	func sheet<Value, Sheet: View>(
		item: QueuedPresentationScope<Value, Never>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Value, @escaping () -> Void) -> Sheet
	) -> some View {
		registerQueuedPresentation(item.entries, fileID: fileID, line: line) { value, grant in
			SheetPresenter(grant: grant) { content(value, grant.dismiss).disabled(grant.dismissal() != nil) }
		}
	}

	func sheet<Destination, Action, Sheet: View>(
		item: QueuedPresentationScope<Destination, Action>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Store<Destination, Action>) -> Sheet
	) -> some View {
		registerQueuedPresentation(item.sheetStores, fileID: fileID, line: line) { child, grant in
			SheetPresenter(grant: grant) { content(child).disabled(grant.dismissal() != nil) }
		}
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
