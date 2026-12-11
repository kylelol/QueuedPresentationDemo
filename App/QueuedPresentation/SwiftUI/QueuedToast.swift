import ComposableArchitecture
import SwiftUI

extension View {
	func queuedToast<Request, Destination, Badge: View>(
		_ presentation: QueuedPresentationState<Request, Destination>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Destination, @escaping () -> Void) -> Badge
	) -> some View {
		queuedToast(presentation, action: { (_: QueuedPresentationAction<Never>) in }, fileID: fileID, line: line) {
			destination, _, dismiss in content(destination, dismiss)
		}
	}

	func queuedToast<Request, Destination, Action, Badge: View>(
		_ presentation: QueuedPresentationState<Request, Destination>,
		action send: @escaping (QueuedPresentationAction<Action>) -> Void,
		fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Destination, @escaping (Action) -> Void, @escaping () -> Void) -> Badge
	) -> some View {
		registerQueuedViews(presentation.entries, canRender: { $0.destination != nil }, fileID: fileID, line: line) { entry, grant in
			if let destination = entry.destination {
				content(destination, { action in
					guard grant.isDisplayed() else { return }
					send(.presented(id: grant.id, action))
				}, { grant.finish() })
			}
		}
	}

	func queuedToast<Item: Identifiable, Badge: View>(
		item: Item?, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Item, @escaping () -> Void) -> Badge
	) -> some View where Item.ID == UUID {
		queuedToasts(items: item.map { [$0] } ?? [], fileID: fileID, line: line, content: content)
	}

	func queuedToasts<Items: Collection, Badge: View>(
		items: Items, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Items.Element, @escaping () -> Void) -> Badge
	) -> some View where Items.Element: Identifiable, Items.Element.ID == UUID {
		registerQueuedViews(items, fileID: fileID, line: line) { item, grant in
			content(item) { grant.finish() }
		}
	}
}

struct ToastLane<Intent: QueuedPresentationIntent>: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	let queue: StoreOf<PresentationQueueFeature<Intent>>
	let placement: ToastPlacement
	let declarations: [UUID: QueuedViewDeclaration]

	var body: some View {
		let grant = queue.activeToasts[placement]
		let view = grant.flatMap { declarations[$0.id] }
		Color.clear
			.allowsHitTesting(false)
			.overlay(alignment: placement == .top ? .top : .bottom) {
				if let grant, let view, view.canRender {
					view.render(PresentationGrant(queue, id: grant.id))
						.padding(.horizontal)
						.padding(.vertical, 12)
						.onAppear {
							queue.send(.presenterAttached(grant.id, at: view.site))
							AccessibilityNotification.Announcement(grant.intent.title).post()
							queue.send(.toastAppeared(grant.id))
						}
						.id(grant.id)
						.transition(transition)
				}
			}
			.clipped()
			.animation(.easeOut(duration: 0.24), value: view?.canRender == true ? grant?.id : nil)
	}

	private var transition: AnyTransition {
		let edge: Edge = placement == .top ? .top : .bottom
		let effect: AnyTransition = reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
		// On a same-edge handoff the old label clears before the next one fades in.
		return .asymmetric(
			insertion: effect.animation(.easeOut(duration: 0.24).delay(0.14)),
			removal: effect.animation(.easeIn(duration: 0.14))
		)
	}
}
