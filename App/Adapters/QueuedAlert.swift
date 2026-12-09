import ComposableArchitecture
import SwiftUI

extension View {
	func queuedAlert<Action>(
		_ state: AlertState<Action>?, fileID: String = #fileID, line: UInt = #line,
		response: @escaping (Action) -> StreamAlertResponse
	) -> some View {
		registerQueuedViews(state.map { [$0] } ?? [], fileID: fileID, line: line) { alert, queue, grant in
			AlertPresenter(queue: queue, grant: grant, alert: alert, response: response)
		}
	}
}

private struct AlertPresenter<Action>: View {
	let queue: StoreOf<PresentationQueueFeature>
	let grant: PresentationQueueFeature.Request
	let alert: AlertState<Action>
	let response: (Action) -> StreamAlertResponse

	var body: some View {
		let closing = queue.dismissingModalID == grant.id
		let visible = Binding<AlertState<Action>?>(
			get: { queue.activeModal?.id == grant.id && queue.dismissingModalID != grant.id ? alert : nil },
			set: { if $0 == nil { queue.send(.dismissModal(grant.id)) } }
		)
		Color.clear
			.allowsHitTesting(false)
			.alert(visible) { (action: Action?) in
				if let action { queue.send(.alertButtonTapped(grant.id, response(action))) }
				else { queue.send(.dismissModal(grant.id)) }
			}
			.onAppear { queue.send(.modalPresenterMounted(grant.id)) }
			.task(id: closing) {
				// Native alerts can write nil before invoking their button callback.
				guard closing else { return }
				await Task.yield()
				guard !Task.isCancelled else { return }
				queue.send(.finished(grant.id))
			}
	}
}
