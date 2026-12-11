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
		let id = try #require(store.state.$draft.entries.first?.id)
		#expect(store.state.draft == nil && !store.state.isIdle)
		await store.send(.editTapped)
		await store.send(.draft(.presented(id: id, .saveTapped)))
		#expect(store.state.draft == nil && store.state.saving == nil)
		#expect(store.state.$draft.entries.map(\.id) == [id])
		await store.send(.draft(.lifecycle(id: id, .granted)))
		let draft = try #require(store.state.draft)
		#expect(draft.id == id && draft.text == "Original")
		await store.send(.draft(.presented(id: id, .textChanged("Updated"))))
		await store.send(.draft(.presented(id: id, .saveTapped)))
		#expect(store.state.draft == nil && store.state.$draft.entries.isEmpty)
		#expect(store.state.saving == .init(requestID: draft.id, text: "Updated"))
		await clock.advance(by: .milliseconds(100))
		await store.receive(\.saveCompleted, draft.id)
		let toast = try #require(store.state.$saveToast.entries.first)
		#expect(store.state.savedText == "Updated" && store.state.saving == nil)
		#expect(store.state.saveToast == nil)
		#expect(toast.request == "Editor A saved")
		await store.send(.saveCompleted(draft.id))
		#expect(store.state.$saveToast.entries.map(\.id) == [toast.id])
		await store.send(.saveToast(.lifecycle(id: toast.id, .ended(.withdrawn))))
		#expect(store.state.$saveToast.entries.isEmpty)
		await store.finish()
	}

	@Test(arguments: [true, false])
	func cancelAndSwipeDiscardLocallyAndKeepOldCallbacksOutOfTheNextDraft(cancelButton: Bool) async throws {
		let store = makeStore()
		await store.send(.editTapped)
		let first = try #require(store.state.$draft.entries.first?.id)
		await store.send(.draft(.lifecycle(id: first, .granted)))
		await store.send(.draft(.presented(id: first, .textChanged("Discard me"))))
		if cancelButton {
			await store.send(.draft(.presented(id: first, .cancelTapped)))
			await store.receive(\.draft.dismiss, first)
		} else {
			await store.send(.draft(.lifecycle(id: first, .dismissing)))
			await store.send(.draft(.presented(id: first, .saveTapped)))
			await store.send(.draft(.presented(id: first, .textChanged("Too late"))))
			#expect(store.state.draft?.closing == true && store.state.draft?.text == "Discard me")
			#expect(store.state.saving == nil)
			await store.send(.draft(.lifecycle(id: first, .ended(.dismissed))))
		}
		#expect(store.state.draft == nil && store.state.savedText == "Original")
		await store.send(.editTapped)
		let next = try #require(store.state.$draft.entries.first?.id)
		await store.send(.draft(.lifecycle(id: next, .granted)))
		#expect(next != first)
		await store.send(.draft(.lifecycle(id: first, .ended(.dismissed))))
		await store.send(.draft(.presented(id: first, .textChanged("Stale"))))
		await store.send(.draft(.presented(id: first, .cancelTapped)))
		await store.send(.draft(.presented(id: first, .saveTapped)))
		#expect(store.state.draft?.id == next && store.state.draft?.text == "Original")
		#expect(store.state.saving == nil && store.state.$saveToast.entries.isEmpty)
		await store.send(.cancelDraft)
		#expect(store.state.draft == nil)
		await store.finish()
	}

	@Test func cancelImmediatelyPreventsSavingTheDiscardedText() throws {
		let store = Store(initialState: EditorFeature.State(owner: .init(id: UUID(), name: "Editor"))) {
			EditorFeature()
		} withDependencies: {
			$0.uuid = .incrementing
			$0.continuousClock = ImmediateClock()
		}
		store.send(.editTapped)
		let id = try #require(store.$draft.entries.first?.id)
		store.send(.draft(.lifecycle(id: id, .granted)))
		store.send(.draft(.presented(id: id, .textChanged("Discard me"))))
		store.send(.draft(.presented(id: id, .cancelTapped)))
		store.send(.draft(.presented(id: id, .saveTapped)))
		#expect(store.saving == nil && store.savedText.isEmpty)
	}

	@Test func twoSaveAcknowledgementsKeepDistinctToastsUntilEachEnds() async throws {
		let clock = TestClock()
		let store = makeStore(clock: clock)
		for _ in 0..<2 {
			await store.send(.editTapped)
			let id = try #require(store.state.$draft.entries.first?.id)
			await store.send(.draft(.lifecycle(id: id, .granted)))
			await store.send(.draft(.presented(id: id, .saveTapped)))
			await clock.advance(by: .milliseconds(100))
			await store.receive(\.saveCompleted, id)
		}
		let notices = store.state.$saveToast.entries
		try #require(notices.count == 2)
		#expect(notices[0].id != notices[1].id)
		#expect(notices.map(\.request) == ["Editor A saved", "Editor A saved"])
		await store.send(.saveToast(.lifecycle(id: notices[0].id, .ended(.withdrawn))))
		#expect(store.state.$saveToast.entries.map(\.id) == [notices[1].id])
		await store.send(.saveToast(.lifecycle(id: notices[1].id, .ended(.withdrawn))))
		#expect(store.state.$saveToast.entries.isEmpty)
		await store.finish()
	}
}
