import ComposableArchitecture
import Foundation
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct EditorFeatureTests {
	private func makeStore(clock: TestClock<Duration> = TestClock()) -> TestStoreOf<EditorFeature> {
		let store = TestStore(initialState: EditorFeature.State(
			owner: EditorOwner(id: UUID(), name: "Editor A"), savedText: "Original"
		)) { EditorFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.continuousClock = clock
		}
		store.exhaustivity = .off
		return store
	}

	@Test func editCreatesOneOwnedDraftAndSaveAcknowledgesExactlyOnceAfterDismissal() async throws {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		await store.send(.editTapped)
		let draft = try #require(store.state.draft)
		#expect(draft.text == "Original")
		#expect(store.state.ownedPresentations.map(\.id) == [draft.id])
		await store.send(.editTapped)
		#expect(store.state.draft?.id == draft.id)
		await store.send(.draft(.presented(.textChanged(draft.id, "Updated"))))
		await store.send(.draft(.presented(.saveTapped(draft.id))))
		#expect(store.state.draft == nil && store.state.ownedPresentations.isEmpty)
		#expect(store.state.saving == .init(requestID: draft.id, text: "Updated"))
		await clock.advance(by: .milliseconds(100))
		await store.receive(\.saveCompleted, draft.id)
		let toast = try #require(store.state.saveNotices.first)
		#expect(store.state.savedText == "Updated" && store.state.saving == nil)
		#expect(toast.message == "Editor A saved")
		await store.send(.saveCompleted(draft.id))
		#expect(store.state.ownedPresentations.map(\.id) == [toast.id])
		await store.send(.presentationEnded(toast.id))
		#expect(store.state.saveNotices.isEmpty)
		await store.finish()
	}

	@Test(arguments: [true, false])
	func cancelAndSwipeDiscardLocallyAndKeepOldCallbacksOutOfTheNextDraft(cancelButton: Bool) async throws {
		let store = makeStore()
		await store.send(.editTapped)
		let first = try #require(store.state.draft?.id)
		await store.send(.draft(.presented(.textChanged(first, "Discard me"))))
		if cancelButton {
			await store.send(.draft(.presented(.cancelTapped(first))))
		} else {
			await store.send(.closing(first))
			await store.send(.draft(.presented(.saveTapped(first))))
			await store.send(.draft(.presented(.textChanged(first, "Too late"))))
			#expect(store.state.draft?.closing == true && store.state.draft?.text == "Discard me")
			#expect(store.state.saving == nil)
			await store.send(.presentationEnded(first))
		}
		#expect(store.state.draft == nil && store.state.savedText == "Original")
		await store.send(.editTapped)
		let next = try #require(store.state.draft?.id)
		#expect(next != first)
		await store.send(.presentationEnded(first))
		await store.send(.draft(.presented(.textChanged(first, "Stale"))))
		await store.send(.draft(.presented(.cancelTapped(first))))
		await store.send(.draft(.presented(.saveTapped(first))))
		#expect(store.state.draft?.id == next && store.state.draft?.text == "Original")
		#expect(store.state.saving == nil && store.state.saveNotices.isEmpty)
		await store.send(.draft(.dismiss))
		#expect(store.state.draft == nil)
		await store.finish()
	}

	@Test func twoSaveAcknowledgementsKeepDistinctToastsUntilEachEnds() async throws {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		for _ in 0..<2 {
			await store.send(.editTapped)
			let id = try #require(store.state.draft?.id)
			await store.send(.draft(.presented(.saveTapped(id))))
			await clock.advance(by: .milliseconds(100))
			await store.receive(\.saveCompleted, id)
		}
		let notices = store.state.ownedPresentations
		try #require(notices.count == 2)
		#expect(notices[0].id != notices[1].id)
		#expect(notices.map(\.intent) == [.activity("Editor A saved"), .activity("Editor A saved")])
		await store.send(.presentationEnded(notices[0].id))
		#expect(store.state.saveNotices.map(\.id) == [notices[1].id])
		await store.send(.presentationEnded(notices[1].id))
		#expect(store.state.ownedPresentations.isEmpty)
		await store.finish()
	}
}
