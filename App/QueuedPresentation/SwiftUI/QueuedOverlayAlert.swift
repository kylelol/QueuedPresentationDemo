import SwiftUI

extension View {
	func queuedOverlayAlert<Input, Item, Action, Response, Card: View>(
		item: QueuedPresentationState<Input, Item>, fileID: String = #fileID, line: UInt = #line,
		response: @escaping (Action) -> Response,
		@ViewBuilder content: @escaping (Item, @escaping (Action) -> Void, @escaping () -> Void) -> Card
	) -> some View {
		registerQueuedViews(item.entries, canRender: { $0.destination != nil }, fileID: fileID, line: line) { entry, grant in
			if let value = entry.destination {
				overlayAlertCard(content(value, { grant.respond(response($0)) }, grant.dismiss), grant: grant)
			}
		}
	}

	func queuedOverlayAlert<Item: Identifiable, Action, Response, Card: View>(
		item: Item?, fileID: String = #fileID, line: UInt = #line,
		response: @escaping (Action) -> Response,
		@ViewBuilder content: @escaping (Item, @escaping (Action) -> Void, @escaping () -> Void) -> Card
	) -> some View where Item.ID == UUID {
		registerQueuedView(item, fileID: fileID, line: line) { item, grant in
			overlayAlertCard(content(item, { grant.respond(response($0)) }, grant.dismiss), grant: grant)
		}
	}

	private func overlayAlertCard(_ card: some View, grant: PresentationGrant) -> some View {
		ZStack {
			Color.black.opacity(0.38).accessibilityHidden(true)
			ViewThatFits(in: .vertical) {
				card
				ScrollView { card }
			}
			.padding(24)
			.accessibilityAddTraits(.isModal)
			.accessibilityAction(.escape, grant.dismiss)
			.onAppear(perform: grant.appear)
		}
	}
}
