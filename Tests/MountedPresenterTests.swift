import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import QueuedPresentationDemo

@MainActor
@Suite(.serialized)
struct MountedPresenterTests {
	@Test func absentSheetOwnerYieldsToAReadyToastThenPresentsAndRetainsItsNativeDismissalSlot() async throws {
		let queue = makeQueue()
		let requestLine: UInt = #line + 1
		queue.send(.command(.request(.playerDetails)))
		queue.send(.command(.request(.messagePinned)))
		queue.send(.command(.request(.activity("Next"))))
		let sheet = try #require(queue.pending.first { $0.intent == .playerDetails })
		let firstToast = try #require(queue.pending.first { $0.intent == .messagePinned })
		let nextToast = try #require(queue.pending.first { $0.intent == .activity("Next") })
		let item = Item(id: sheet.id, label: "Player details")
		let state = MountState()

		let modifierLine: UInt = #line + 1
		let player = Text("Player").queuedSheet(item: item) { item in
			Text(item.label).onAppear { state.shown.insert(item.id) }
		}
		let view = VStack {
			Text("Other child").queuedSheet(item: Item?.none) { _ in Text("Unused") }
			Text("Channel").queuedToasts(items: [firstToast, nextToast]) { notice, _ in
				Text(notice.intent.title).onAppear { state.shown.insert(notice.id) }
			}
			OptionalChild(state: state, child: player)
		}
		.queuedPresentationHost(queue)

		try await withWindow(view) { host in
			try await eventually { state.shown.contains(firstToast.id) }
			#expect(queue.activeModal == nil)
			#expect(host.presentedViewController == nil)
			#expect(queue.pending.map(\.id) == [sheet.id, nextToast.id])
			#expect(!queue.events.contains { $0.request.id == sheet.id && $0.phase == .granted })

			state.includeChild = true
			try await eventually { queue.availablePresenterIDs.contains(sheet.id) }
			queue.send(.finished(firstToast.id))
			try await eventually {
				state.shown.contains(sheet.id) && queue.mountedModalID == sheet.id
					&& host.presentedViewController?.viewIfLoaded?.window != nil
			}
			let attachments = queue.events.filter { $0.request.id == sheet.id && $0.phase == .presenterAttached }
			let attached = try #require(attachments.first)
			#expect(attachments.count == 1)
			#expect(attached.request.id == sheet.id)
			#expect(attached.source == .init(fileID: #fileID, line: requestLine))
			#expect(attached.modifierSite == .init(fileID: #fileID, line: modifierLine))

			queue.send(.command(.withdraw(.playerDetails)))
			state.includeChild = false
			#expect(queue.dismissingModalID == sheet.id)
			#expect(queue.activeModal == sheet)
			try await eventually {
				state.childDisappeared && host.presentedViewController == nil && state.shown.contains(nextToast.id)
			}
			#expect(queue.events.filter { $0.request.id == sheet.id && $0.phase == .withdrawn }.count == 1)

			queue.send(.finished(sheet.id))
			#expect(queue.activeToasts[.bottom]?.id == nextToast.id)
			queue.send(.finished(nextToast.id))
		}
	}

	@Test(arguments: [false, true])
	func storeSheetUsesTheDraftIDAndDismissesOnlyTheGrantedDraft(replaceWhileClosing: Bool) async throws {
		let owner = EditorOwner(id: UUID(), name: "Editor")
		let editor = Store(initialState: EditorFeature.State(owner: owner)) { EditorFeature() } withDependencies: {
			$0.uuid = .incrementing
		}
		editor.send(.editTapped)
		let firstID = try #require(editor.draft?.id)
		let queue = makeQueue(uuid: .constant(firstID))
		let state = MountState()
		let row = ScopedEditorRow(editor: editor) { draft in
			state.shown.insert(draft.state.id)
			draft.send(.textChanged(draft.state.id, "Edited through the sheet"))
		}
		.queuedPresentationHost(queue)

		try await withWindow(row) { host in
			try await eventually { queue.availablePresenterIDs == [firstID] }
			#expect(state.shown.isEmpty && host.presentedViewController == nil)

			queue.send(.command(.request(.edit(owner))))
			try await eventually { state.shown == [firstID] && queue.mountedModalID == firstID }
			#expect(editor.draft?.text == "Edited through the sheet")
			queue.send(.dismissModal(firstID))
			var expectedID: UUID?
			if replaceWhileClosing {
				editor.send(.draft(.dismiss))
				editor.send(.editTapped)
				expectedID = try #require(editor.draft?.id)
				#expect(expectedID != firstID)
			}
			try await eventually { host.presentedViewController == nil && queue.activeModal == nil }
			#expect(editor.draft?.id == expectedID)
			#expect(queue.events.filter { $0.request.id == firstID && $0.phase == .finished }.count == 1)
		}
	}

	private struct ScopedEditorRow: View {
		@Bindable var editor: StoreOf<EditorFeature>
		let onAppear: (StoreOf<EditorDraftFeature>) -> Void

		var body: some View {
			Text("Editor")
				.queuedSheet(item: $editor.scope(\.draft, action: \.draft)) { draft in
					Text(draft.text).onAppear { onAppear(draft) }
				}
		}
	}

	@Test func differentToastChildrenReportTheirOwnSitesAndRenderOnlyTheirMatchingItems() async throws {
		let queue = makeQueue()
		queue.send(.command(.request(.chatSynced)))
		queue.send(.command(.request(.messagePinned)))
		let top = try #require(queue.pending.first { $0.intent == .chatSynced })
		let bottom = try #require(queue.pending.first { $0.intent == .messagePinned })
		let state = MountState()

		let chatLine: UInt = #line + 1
		let chat = Text("Chat").queuedToast(item: Item(id: top.id, label: "Synced")) { item, _ in
			Text(item.label).onAppear { state.shown.insert(item.id) }
		}
		let channelLine: UInt = #line + 1
		let channel = Text("Channel").queuedToast(item: Item(id: bottom.id, label: "Pinned")) { item, _ in
			Text(item.label).onAppear { state.shown.insert(item.id) }
		}
		let view = VStack {
			Text("Empty").queuedToast(item: Item?.none) { _, _ in
				Text("Unused").onAppear { Issue.record("Rendered a toast from an empty sibling") }
			}
			chat
			channel
		}
		.queuedPresentationHost(queue)

		try await withWindow(view) { _ in
			let expectedIDs: Set = [top.id, bottom.id]
			try await eventually { state.shown == expectedIDs && queue.displayedToasts == expectedIDs }
			let events = queue.events.filter { $0.phase == .presenterAttached }
			#expect(events.count == 2)
			#expect(events.first { $0.request.id == top.id }?.modifierSite == .init(fileID: #fileID, line: chatLine))
			#expect(events.first { $0.request.id == bottom.id }?.modifierSite == .init(fileID: #fileID, line: channelLine))
			queue.send(.finished(top.id))
			#expect(queue.activeToasts[.bottom]?.id == bottom.id)
			queue.send(.finished(bottom.id))
		}
	}

	@Test func losingAndRemountingAnOverlayOwnerRequeuesTheSameAttempt() async throws {
		let queue = makeQueue()
		queue.send(.command(.request(.reviewUnreadMessages)))
		let grant = try #require(queue.pending.first)
		let state = MountState()
		let child = Text("Chat").queuedOverlayAlert(
			item: Item(id: grant.id, label: "Unread messages"),
			response: StreamAlertResponse.unreadPrompt
		) { item, _, _ in
			Text(item.label)
				.onAppear { state.shown.insert(item.id) }
				.onDisappear { state.shown.remove(item.id) }
		}

		let room = VStack {
			Button("Room action") {}
			OptionalChild(state: state, child: child)
		}
		.queuedPresentationHost(queue)
		.onAppear { state.rootAppeared = true }
		.onDisappear { state.rootAppeared = false }

		try await withWindow(room) { _ in
			try await eventually { state.rootAppeared }
			#expect(state.shown.isEmpty)
			#expect(queue.activeModal == nil)
			#expect(queue.pending.first?.id == grant.id)

			state.includeChild = true
			try await eventually {
				state.shown.contains(grant.id) && queue.events.contains { $0.request.id == grant.id && $0.phase == .presenterAttached }
			}

			state.includeChild = false
			try await eventually {
				state.childDisappeared && state.shown.isEmpty && queue.pending.first?.id == grant.id
			}
			#expect(state.rootAppeared)
			#expect(queue.activeModal == nil)

			state.includeChild = true
			try await eventually { state.shown.contains(grant.id) && queue.activeModal?.id == grant.id }
			#expect(queue.events.filter { $0.request.id == grant.id && $0.phase == .granted }.count == 2)
			queue.send(.dismissModal(grant.id))
		}
	}

	@Test func mountingAChildAfterWithdrawalOrExpiryCannotReviveItsAttempt() async throws {
		let clock = TestClock()
		let queue = makeQueue(clock: clock)
		queue.send(.command(.request(.playerDetails)))
		queue.send(.command(.request(.reviewUnreadMessages)))
		let sheet = try #require(queue.pending.first { $0.intent == .playerDetails })
		let overlay = try #require(queue.pending.first { $0.intent == .reviewUnreadMessages })
		let state = MountState()

		let lateChild = Text("Late child")
			.queuedSheet(item: sheet) { item in
				Text("Withdrawn sheet").onAppear { state.shown.insert(item.id) }
			}
			.queuedOverlayAlert(item: overlay, response: StreamAlertResponse.unreadPrompt) { item, _, _ in
				Text("Expired overlay").onAppear { state.shown.insert(item.id) }
			}
		let room = VStack {
			Text("Room")
			OptionalChild(state: state, child: lateChild)
		}
		.queuedPresentationHost(queue)
		.onAppear { state.rootAppeared = true }

		try await withWindow(room) { host in
			try await eventually { state.rootAppeared }
			queue.send(.command(.withdraw(.playerDetails)))
			await clock.advance(by: PresentationQueueFeature.pendingLifetime)
			try await eventually { queue.pending.isEmpty }
			#expect(queue.events.contains { $0.request.id == sheet.id && $0.phase == .withdrawn })
			#expect(queue.events.contains { $0.request.id == overlay.id && $0.phase == .expired })

			state.includeChild = true
			try await eventually { queue.availablePresenterIDs == [sheet.id, overlay.id] }
			#expect(host.presentedViewController == nil)
			#expect(state.shown.isEmpty && queue.activeModal == nil && queue.pending.isEmpty)
			#expect(!queue.events.contains { $0.phase == .granted || $0.phase == .presenterAttached })
		}
	}

	@Test func unselectedChildHostKeepsItsDeclarationsOutOfBothHosts() async throws {
		let outer = makeQueue()
		var paused = PresentationQueueFeature.State()
		paused.visibility = .awaitingDismissal
		let inner = makeQueue(initialState: paused)
		inner.send(.command(.request(.chatSynced)))
		let attempt = try #require(inner.pending.first)
		let state = MountState()
		state.includeChild = true
		let nestedRoom = Text("Inner room")
			.queuedToast(item: attempt) { item, _ in
				Text(item.intent.title).onAppear { state.shown.insert(item.id) }
			}
			.queuedPresentationHost(inner, isSelected: false)
			.onAppear { state.rootAppeared = true }
		let view = VStack {
			Text("Outer room")
			OptionalChild(state: state, child: nestedRoom)
		}
		.queuedPresentationHost(outer)

		try await withWindow(view) { _ in
			try await eventually { state.rootAppeared }
			#expect(inner.availablePresenterIDs.isEmpty)
			#expect(inner.pending.first?.id == attempt.id && inner.activeToasts.isEmpty)
			#expect(outer.availablePresenterIDs.isEmpty && state.shown.isEmpty)

			state.includeChild = false
			try await eventually { state.childDisappeared && inner.availablePresenterIDs.isEmpty }
			#expect(inner.pending.first?.id == attempt.id)
		}
	}

	private struct Item: Identifiable, Equatable {
		let id: UUID
		let label: String
	}

	@Observable
	final class MountState {
		var rootAppeared = false
		var includeChild = false
		var childDisappeared = false
		var shown: Set<UUID> = []
	}

	private struct OptionalChild<Child: View>: View {
		let state: MountState
		let child: Child

		var body: some View {
			if state.includeChild {
				child.onDisappear { state.childDisappeared = true }
			}
		}
	}

	private func makeQueue(
		initialState: PresentationQueueFeature.State = .init(),
		clock: TestClock<Duration> = TestClock(),
		uuid: UUIDGenerator = .incrementing
	) -> StoreOf<PresentationQueueFeature> {
		Store(initialState: initialState) { PresentationQueueFeature() } withDependencies: {
			$0.uuid = uuid
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
		}
	}

	private func withWindow<Root: View>(
		_ view: Root,
		perform: (UIHostingController<Root>) async throws -> Void
	) async throws {
		let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
		let previous = scene.keyWindow
		let window = UIWindow(windowScene: scene)
		let host = UIHostingController(rootView: view)
		window.rootViewController = host
		window.makeKeyAndVisible()
		defer {
			window.isHidden = true
			window.rootViewController = nil
			previous?.makeKey()
		}
		try await perform(host)
	}

	private func eventually(_ check: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
		let clock = ContinuousClock()
		let deadline = clock.now.advanced(by: .seconds(5))
		while !check(), clock.now < deadline { try await clock.sleep(for: .milliseconds(20)) }
		try #require(check(), sourceLocation: sourceLocation)
	}
}
