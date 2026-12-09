import ComposableArchitecture
import SwiftUI

extension View {
	func queuedOverlayAlert<Item: Identifiable, Action, Card: View>(
		item: Item?, fileID: String = #fileID, line: UInt = #line,
		response: @escaping (Action) -> StreamAlertResponse,
		@ViewBuilder content: @escaping (Item, @escaping (Action) -> Void, @escaping () -> Void) -> Card
	) -> some View where Item.ID == UUID {
		registerQueuedViews(item.map { [$0] } ?? [], fileID: fileID, line: line) { item, queue, grant in
			let dismiss = { _ = queue.send(.dismissModal(grant.id)) }
			ZStack {
				Color.black.opacity(0.38)
					.accessibilityHidden(true)
				let card = content(item, { queue.send(.alertButtonTapped(grant.id, response($0))) }, dismiss)
				ViewThatFits(in: .vertical) {
					card
					ScrollView { card }
				}
				.padding(24)
				.accessibilityAddTraits(.isModal)
				.accessibilityAction(.escape, dismiss)
			}
		}
	}
}
