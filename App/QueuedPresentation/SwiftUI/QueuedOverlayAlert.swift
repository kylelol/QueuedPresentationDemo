import SwiftUI

extension View {
	func overlayAlert<Item, Card: View>(
		item: QueuedPresentationScope<Item, Never>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Item, @escaping () -> Void) -> Card
	) -> some View {
		overlayAlert(item: item, fileID: fileID, line: line) { value, _, dismiss in content(value, dismiss) }
	}

	func overlayAlert<Item, Action, Card: View>(
		item: QueuedPresentationScope<Item, Action>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Item, @escaping (Action) -> Void, @escaping () -> Void) -> Card
	) -> some View {
		registerQueuedPresentation(item.entries, fileID: fileID, line: line) { value, grant in
			overlayAlertCard(content(value, grant.respondToOwner, grant.dismiss), grant: grant)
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
