import ComposableArchitecture
import SwiftUI

/// Capabilities for one occurrence. Read the current store when a native callback arrives.
@MainActor
struct PresentationGrant: Identifiable {
	let id: UUID
	let isActive: () -> Bool
	let dismissal: () -> ModalDismissal?
	let isDisplayed: () -> Bool
	let dismiss: () -> Void
	let finish: () -> Void
	let mount: () -> Void
	let appear: () -> Void
	private let sendResponse: (Any) -> Void

	init<Intent>(_ queue: StoreOf<PresentationQueueFeature<Intent>>, id: UUID) {
		self.id = id
		isActive = { queue.activeModal?.id == id }
		dismissal = { queue.activeModal?.id == id ? queue.modalDismissal : nil }
		isDisplayed = { queue.displayedToasts.contains(id) }
		dismiss = { queue.send(.dismissModal(id)) }
		finish = { queue.send(.finished(id)) }
		mount = { queue.send(.modalPresenterMounted(id)) }
		appear = { queue.send(.modalAppeared(id)) }
		sendResponse = { value in
			// Declarations from unrelated child views share a single SwiftUI preference.
			guard let response = value as? Intent.Response else {
				reportIssue("The queued alert response type does not match the presentation host.")
				return
			}
			queue.send(.alertButtonTapped(id, response))
		}
	}

	func respond<Response>(_ response: Response) {
		sendResponse(response)
	}

	func nativeItem<Item>(_ value: Item) -> Binding<Item?> {
		Binding(
			get: { isActive() && dismissal() == nil ? value : nil },
			set: { if $0 == nil { dismiss() } }
		)
	}
}
