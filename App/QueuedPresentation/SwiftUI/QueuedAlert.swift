import ComposableArchitecture
import SwiftUI

extension View {
	func alert<Action>(
		_ item: QueuedPresentationScope<AlertState<Action>, Action>, fileID: String = #fileID, line: UInt = #line
	) -> some View {
		registerQueuedPresentation(item.entries, fileID: fileID, line: line) { alert, grant in
			AlertPresenter(grant: grant, alert: alert)
		}
	}
}

private struct AlertPresenter<Action>: View {
	let grant: PresentationGrant
	let alert: AlertState<Action>

	var body: some View {
		let closing = grant.dismissal() != nil
		Color.clear
			.allowsHitTesting(false)
			.alert(grant.nativeItem(alert)) { (action: Action?) in
				if let action { grant.respondToOwner(action) }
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
