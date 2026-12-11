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

	@Test func hasRequestTracksWaitingAndGrantedValuesUntilCancelled() {
		@QueuedPresentation var sheet: String?
		let id = UUID()
		#expect(!$sheet.hasRequest)
		$sheet.request(id: id, "First")
		#expect($sheet.hasRequest && sheet == nil)
		$sheet.grant(id)
		#expect($sheet.hasRequest && sheet == "First")
		$sheet.cancelAll()
		#expect(!$sheet.hasRequest && sheet == nil)
	}

	@Test func requestingByPayloadIDBuildsOnceAndCapturesTheCallSite() throws {
		@QueuedPresentation var alert: AlertState<Never>?
		var builds = 0
		func makeAlert() -> AlertState<Never> {
			builds += 1
			return AlertState { TextState("Finished") }
		}
		let requestLine: UInt = #line + 1
		$alert.request(id: \.id, makeAlert())
		let entry = try #require($alert.entries.first)
		#expect(entry.id == entry.request.id)
		#expect(entry.source == PresentationSource(fileID: #fileID, line: requestLine))
		$alert.request(id: \.id, makeAlert())
		#expect(builds == 1)
	}

	private struct EditRequest {
		let documentID: UUID
		let savedText: String
	}

	@Test func requestBuilderRunsOncePerOccurrenceAndCapturesTheCaller() throws {
		try withDependencies {
			$0.uuid = .incrementing
		} operation: {
			@QueuedPresentation var sheet: PlayerDetailsFeature.State?
			var builtIDs: [UUID] = []
			let requestLine: UInt = #line + 2
			func requestDetails() {
				$sheet.request { id in
					builtIDs.append(id)
					return PlayerDetailsFeature.State(id: id)
				}
			}

			requestDetails()
			let first = try #require($sheet.entries.first)
			#expect(first.request.id == first.id && sheet == nil)
			#expect(first.source == PresentationSource(fileID: #fileID, line: requestLine))
			requestDetails()
			$sheet.grant(first.id)
			requestDetails()
			#expect(builtIDs == [first.id] && sheet?.id == first.id)

			$sheet.remove(first.id)
			requestDetails()
			let second = try #require($sheet.entries.first)
			#expect(second.id == UUID(1) && second.request.id == second.id)
			#expect(builtIDs == [first.id, second.id] && sheet == nil)
		}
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
