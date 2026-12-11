import ComposableArchitecture
import SwiftUI

extension View {
	func queuedAlert<Input, Action, Response>(
		_ presentation: QueuedPresentationState<Input, AlertState<Action>>, fileID: String = #fileID, line: UInt = #line,
		response: @escaping (Action) -> Response
	) -> some View {
		registerQueuedViews(presentation.entries, canRender: { $0.destination != nil }, fileID: fileID, line: line) { entry, grant in
			if let alert = entry.destination {
				AlertPresenter(grant: grant, alert: alert, response: response)
			}
		}
	}
}

private struct AlertPresenter<Action, Response>: View {
	let grant: PresentationGrant
	let alert: AlertState<Action>
	let response: (Action) -> Response

	var body: some View {
		let closing = grant.dismissal() != nil
		Color.clear
			.allowsHitTesting(false)
			.alert(grant.nativeItem(alert)) { (action: Action?) in
				if let action { grant.respond(response(action)) }
				else { grant.dismiss() }
			}
			.onAppear { grant.mount() }
			.task(id: closing) {
				// Native alerts can write nil before invoking their button callback.
				guard closing else { return }
				await Task.yield()
				guard !Task.isCancelled else { return }
				grant.finish()
			}
	}
}
