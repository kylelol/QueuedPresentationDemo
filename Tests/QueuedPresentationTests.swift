import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

struct QueuedPresentationTests {
	// A feature can supply a type with no conformances, and no ID.
	fileprivate struct MyToast {
		let message: String
	}

	@ObservableState
	fileprivate struct FeatureState {
		@ObservationStateIgnored @QueuedPresentation var toast: MyToast?
	}

	@Test func theWrapperIdentifiesOccurrencesOfAnUnconstrainedFeatureType() throws {
		try withDependencies {
			$0.uuid = .incrementing
		} operation: {
			var state = FeatureState()
			let toast = MyToast(message: "Saved")
			state.$toast.append(toast)
			state.$toast.append(toast)
			let entries = state.$toast.entries
			try #require(entries.count == 2)
			#expect(entries[0].id != entries[1].id)
			#expect(state.toast == nil)
			state.$toast.grant(entries[0].id)
			#expect(state.toast?.message == "Saved")
			state.$toast.remove(entries[0].id)
			#expect(state.toast == nil)
			state.$toast.grant(entries[1].id)
			state.$toast.remove(entries[0].id)
			#expect(state.toast?.message == "Saved")
		}
	}

	private struct EditRequest {
		let documentID: UUID
		let savedText: String
	}

	@Test func sheetDraftIsCreatedFromItsRequestOnlyOnGrant() throws {
		try withDependencies {
			$0.uuid = .incrementing
		} operation: {
			@QueuedPresentationState(request: EditRequest.self) var sheet: EditorDraftFeature.State?
			let request = EditRequest(documentID: UUID(), savedText: "Original")
			$sheet.request(request)
			let entry = try #require($sheet.entries.first)
			#expect(sheet == nil)
			$sheet.grant(entry.id) { input in
				EditorDraftFeature.State(id: input.documentID, title: "Editor A", text: input.savedText)
			}
			#expect(sheet?.id == request.documentID && sheet?.text == "Original")
			$sheet.remove(entry.id)
			#expect(sheet == nil && $sheet.entries.isEmpty)
		}
	}
}
