import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import QueuedPresentationDemo

@MainActor
@Suite(.serialized)
struct MountedPresenterTests {
	@Test func inlineModifierUsesTheAnchorsLayoutAndRejectsCallbacksFromAnEarlierGrant() async throws {
		let stream = Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		let queue = stream.scope(state: \.queue, action: \.queue)
		@Bindable var header = stream.scope(state: \.header, action: \.header)
		let mount = MountState()
		var offlineDismissals: [() -> Void] = []
		var acknowledgements: [() -> Void] = []
		var directions: [LayoutDirection] = []
		let site: UInt = #line + 2
		let anchor = Text("Room")
			.queuedInline(item: $header.scope(\.$notice, action: \.notice)) { title, item in
				VStack {
					title
					if let item {
						InlineLocationProbe { direction in
							directions.append(direction)
							switch item.value {
							case .offline: offlineDismissals.append(item.dismiss)
							case .mention: acknowledgements.append { item.send(.acknowledge) }
							}
						}
						.id(item.id)
					}
				}
			}
			.environment(\.layoutDirection, .rightToLeft)
		let view = OptionalChild(state: mount, child: anchor)
			.queuedPresentationHost(queue)
			.environment(\.layoutDirection, .leftToRight)

		header.send(.connectionChanged(isOnline: false))
		let offline = try #require(queue.pending.first?.id)
		try await withWindow(view) { _ in
			#expect(header.notice == nil)
			mount.includeChild = true
			try await eventually { offlineDismissals.count == 1 && queue.events.contains { $0.phase == .appeared && $0.request.id == offline } }
			#expect(queue.events.contains { $0.phase == .presenterAttached && $0.modifierSite == .init(fileID: #fileID, line: site) })
			header.send(.mentionReceived)
			try await eventually { acknowledgements.count == 1 }
			header.send(.mentionReceived)
			let secondMention = try #require(header.$notice.entries.last?.id)
			try await eventually { queue.availablePresenterIDs.contains(secondMention) }
			acknowledgements[0]()
			try await eventually { acknowledgements.count == 2 }
			acknowledgements[0]()
			#expect(header.notice == .mention && header.mentionsRead == 1)
			acknowledgements[1]()
			try await eventually { offlineDismissals.count == 2 }
			offlineDismissals[0]()
			#expect(header.notice == .offline && header.mentionsRead == 2)
			#expect(directions == [.rightToLeft, .rightToLeft, .rightToLeft, .rightToLeft])
			offlineDismissals[1]()
			try await eventually { !header.$notice.hasRequest && queue.activeInline.isEmpty }
		}
	}

	private struct InlineLocationProbe: View {
		@Environment(\.layoutDirection) var direction
		let appeared: (LayoutDirection) -> Void
		var body: some View { Text("Inline").onAppear { appeared(direction) } }
	}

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
		let stream = Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		@Bindable var editor = try #require(stream.scope(state: \.editors, action: \.editors).first { _ in true })
		let queue = stream.scope(state: \.queue, action: \.queue)
		editor.send(.editTapped)
		let firstID = try #require(editor.$draft.entries.first?.id)
		#expect(editor.draft == nil && queue.pending.first?.id == firstID)
		let state = MountState()
		var cancelFromSheet: (() -> Void)?
		let modifierLine: UInt = #line + 2
		let row = Text("Editor")
			.sheet(item: $editor.scope(\.$draft, action: \.draft)) { draft in
				Text(draft.text).onAppear {
					state.shown.insert(draft.state.id)
					cancelFromSheet = { draft.send(.cancelTapped) }
					draft.send(.textChanged("Edited through the sheet"))
				}
			}
			.queuedPresentationHost(queue)

		try await withWindow(row) { host in
			try await eventually { state.shown == [firstID] && queue.mountedModalID == firstID }
			#expect(editor.draft?.text == "Edited through the sheet")
			let attachment = try #require(queue.events.first { $0.request.id == firstID && $0.phase == .presenterAttached })
			#expect(attachment.modifierSite == PresentationSource(fileID: #fileID, line: modifierLine))
			if replaceWhileClosing {
				queue.send(.dismissModal(firstID))
				editor.send(.cancelDraft)
				editor.send(.editTapped)
				let replacement = try #require(editor.$draft.entries.first?.id)
				#expect(replacement != firstID && editor.draft == nil)
				try await eventually { state.shown.contains(replacement) && queue.mountedModalID == replacement }
				#expect(editor.draft?.id == replacement)
				queue.send(.dismissModal(replacement))
			} else {
				let cancel = try #require(cancelFromSheet)
				cancel()
			}
			try await eventually { editor.draft == nil }
			try await eventually { host.presentedViewController == nil && queue.activeModal == nil }
			#expect(queue.events.filter { $0.request.id == firstID && $0.phase == .finished }.count == 1)
		}
	}

	@Test func ordinaryAndQueuedScopedSheetsUseTheirOwnOverloads() async throws {
		let immediateID = UUID(), queuedID = UUID()
		var initial = MixedSheetState()
		initial.immediate = .init(id: immediateID)
		initial.$queued.request(id: queuedID, .init(id: queuedID))
		let store = Store(initialState: initial) {
			EmptyReducer<MixedSheetState, MixedSheetAction>()
				.ifLet(\.$immediate, action: \.immediate) { PlayerDetailsFeature() }
		}
		let mounted = MountState()
		// An ordinary sheet can present without installing a queue host.
		try await withWindow(MixedSheetView(store: store, mounted: mounted)) { host in
			try await eventually { mounted.shown.contains(immediateID) && host.presentedViewController != nil }
			store.send(.immediate(.dismiss))
			try await eventually { host.presentedViewController == nil }
			#expect(mounted.shown == [immediateID])
			#expect(store.queued == nil && store.$queued.entries.map(\.id) == [queuedID])
		}
	}

	@Test func channelModifierObservesRequestsAndRendersSuccessiveGrantedDestinations() async throws {
		let clock = TestClock()
		let stream = Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
		}
		let channel = stream.scope(state: \.room.conversation.channel, action: \.room.conversation.channel)
		let view = ChannelView(store: channel)
			.queuedPresentationHost(stream.scope(state: \.queue, action: \.queue))

		try await withWindow(view) { _ in
			channel.send(.queueThreeToasts)
			let entries = channel.$activityToast.entries
			#expect(entries.count == 3)
			for entry in entries {
				try await eventually { stream.queue.displayedToasts == [entry.id] }
				#expect(channel.activityToast == entry.request)
				stream.send(.queue(.finished(entry.id)))
			}
			#expect(channel.activityToast == nil && channel.$activityToast.entries.isEmpty)
		}
	}

	@Test func scopedToastButtonsAddressOnlyTheirDisplayedOccurrence() async throws {
		@Bindable var store = Store(initialState: ToastRoom.State()) { ToastRoom() } withDependencies: {
			$0.presentationClock = AnyClock(TestClock<Duration>())
			$0.uuid = .incrementing
		}
		let queue = store.scope(state: \.queue, action: \.queue)
		var undo: [String: () -> Void] = [:]
		var close: [String: () -> Void] = [:]
		let view = Text("Toasts")
			.toast(item: $store.scope(\.$toast, action: \.toast)) { message, send, dismiss in
				Text(message).onAppear {
					undo[message] = { send(.undo) }
					close[message] = dismiss
				}
			}
			.queuedPresentationHost(queue)
		store.send(.append("First"))
		store.send(.append("Second"))
		try await withWindow(view) { _ in
			try await eventually { undo["First"] != nil && queue.displayedToasts.count == 1 }
			let first = try #require(queue.activeToasts[.bottom]?.id)
			undo["First"]?()
			#expect(store.undone == [first])
			close["First"]?()

			try await eventually { undo["Second"] != nil && queue.displayedToasts.count == 1 }
			let second = try #require(queue.activeToasts[.bottom]?.id)
			undo["First"]?()
			close["First"]?()
			#expect(queue.activeToasts[.bottom]?.id == second && store.undone == [first])
			undo["Second"]?()
			#expect(store.undone == [first, second])
			close["Second"]?()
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

	@Test func scopedOverlayUpdatesItsContentAndRoutesOnlyTheCurrentButtons() async throws {
		let stream = Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.presentationClock = AnyClock(TestClock<Duration>())
			$0.uuid = .incrementing
		}
		@Bindable var chat = stream.scope(state: \.room.conversation.channel.chat, action: \.room.conversation.channel.chat)
		let queue = stream.scope(state: \.queue, action: \.queue)
		var visibleCount: Int?
		var markRead: (() -> Void)?
		var later: (() -> Void)?
		chat.send(.messagesReceived(2))
		let firstID = try #require(chat.$unreadPrompt.entries.first?.id)
		#expect(queue.pending.first?.id == firstID && chat.unreadPrompt == nil)
		let site: UInt = #line + 2
		let view = Text("Chat")
			.overlayAlert(item: $chat.scope(\.$unreadPrompt, action: \.unreadPrompt)) { prompt, respond, dismiss in
				Text("\(prompt.count)").onChange(of: prompt.count, initial: true) { _, count in
					visibleCount = count
					markRead = { respond(.markAllRead) }
					later = dismiss
				}
			}
			.queuedPresentationHost(queue)
		try await withWindow(view) { _ in
			try await eventually { visibleCount == 2 }
			chat.send(.messagesReceived(3))
			try await eventually { visibleCount == 5 }
			let attachment = try #require(queue.events.first { $0.phase == .presenterAttached })
			#expect(attachment.modifierSite == .init(fileID: #fileID, line: site))
			let firstButton = try #require(markRead)
			let firstDismiss = try #require(later)
			firstButton()
			#expect(chat.unreadCount == 0 && queue.activeModal == nil)

			chat.send(.messagesReceived(1))
			try await eventually { visibleCount == 1 }
			let nextID = try #require(queue.activeModal?.id)
			firstButton()
			firstDismiss()
			#expect(queue.activeModal?.id == nextID && chat.unreadCount == 1)
			#expect(queue.events.compactMap(\.response) == [.unreadPrompt(.markAllRead)])
			let dismiss = try #require(later)
			dismiss()
			#expect(queue.activeModal == nil && chat.unreadCount == 1)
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
			await clock.advance(by: StreamPresentationQueue.pendingLifetime)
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
		var paused = StreamPresentationQueue.State()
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

	private enum DownloadIntent: QueuedPresentationIntent {
		case confirmRemoval, downloadComplete
		enum Response: Equatable, Sendable { case confirm }

		var title: String { self == .confirmRemoval ? "Remove download?" : "Download complete" }
		var kind: QueuedPresentationKind { self == .confirmRemoval ? .overlayAlert : .toast(.bottom) }
		func accepts(_ response: Response) -> Bool { self == .confirmRemoval }
	}

	@Test func aSecondDomainCanHostAnOverlayAndRouteItsOwnResponse() async throws {
		typealias DownloadQueue = PresentationQueueFeature<DownloadIntent>
		let queue = Store(initialState: DownloadQueue.State()) { DownloadQueue() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		queue.send(.command(.submit([.confirmRemoval, .downloadComplete])))
		let overlay = try #require(queue.pending.first)
		let toast = try #require(queue.pending.last)
		let state = MountState()
		var confirm: (() -> Void)?
		let view = Text("Downloads")
			.queuedOverlayAlert(item: overlay, response: { (action: DownloadIntent.Response) in action }) { _, respond, _ in
				Button("Remove") { respond(.confirm) }.onAppear { confirm = { respond(.confirm) } }
			}
			.queuedToast(item: toast) { item, _ in Text(item.intent.title).onAppear { state.shown.insert(item.id) } }
			.queuedPresentationHost(queue)
		try await withWindow(view) { _ in
			try await eventually { confirm != nil }
			#expect(queue.activeModal?.id == overlay.id && queue.pending.map(\.id) == [toast.id])
			confirm?()
			confirm?()
			try await eventually { state.shown.contains(toast.id) }
			#expect(queue.events.compactMap(\.response) == [.confirm])
			queue.send(.finished(toast.id))
		}
	}

	@Reducer
	fileprivate struct NoticeRoom {
		@ObservableState
		struct State {
			var queue = StreamPresentationQueue.State()
			@ObservationStateIgnored @QueuedPresentation var alert: AlertState<Never>?
			@ObservationStateIgnored @QueuedPresentation var overlay: String?
		}

		enum Action {
			case alert(QueuedPresentationAction<Never>)
			case overlay(QueuedPresentationAction<Never>)
			case queue(StreamPresentationQueue.Action)
		}

		static var presentations: StreamPresentations<Self> {
			.init(
				.alert(\.$alert, action: \.alert, intent: .reconnectChat),
				.overlayAlert(\.$overlay, action: \.overlay, intent: .reviewUnreadMessages)
			)
		}

		var body: some ReducerOf<Self> {
			EmptyReducer()
				.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
		}
	}

	@Test func dismissOnlyAlertAndOverlayReleaseTheirTurnsWithoutSendingAResponse() async throws {
		var state = NoticeRoom.State()
		let alert = AlertState<Never> { TextState("Information") }
		state.$alert.request(id: alert.id, alert)
		let overlayID = UUID()
		state.$overlay.request(id: overlayID, "All caught up")
		@Bindable var store = Store(initialState: state) { NoticeRoom() } withDependencies: {
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		let queue = store.scope(state: \.queue, action: \.queue)
		var closeOverlay: (() -> Void)?
		let view = Text("Notices")
			.alert($store.scope(\.$alert, action: \.alert))
			.overlayAlert(item: $store.scope(\.$overlay, action: \.overlay)) { message, dismiss in
				Text(message).onAppear { closeOverlay = dismiss }
			}
			.queuedPresentationHost(queue)

		try await withWindow(view) { _ in
			try await eventually { queue.mountedModalID == alert.id }
			queue.send(.dismissModal(alert.id))
			try await eventually { closeOverlay != nil }
			#expect(store.alert == nil && queue.activeModal?.id == overlayID)
			let dismiss = try #require(closeOverlay)
			dismiss()
			#expect(store.overlay == nil && queue.activeModal == nil && queue.registrations.isEmpty)
			#expect(queue.interactionCount == 0)
		}
	}

	@Reducer
	fileprivate struct ToastRoom {
		@ObservableState
		struct State {
			var queue = StreamPresentationQueue.State()
			@ObservationStateIgnored @QueuedPresentation var toast: String?
			var undone: [UUID] = []
		}

		enum Action {
			enum Button { case undo }
			case append(String)
			case toast(QueuedPresentationAction<Button>)
			case queue(StreamPresentationQueue.Action)
		}

		static var presentations: StreamPresentations<Self> {
			.toast(\.$toast, action: \.toast, intent: { _, message in .activity(message) })
		}

		var body: some ReducerOf<Self> {
			Reduce { state, action in
				switch action {
				case let .append(message): state.$toast.append(message)
				case let .toast(.presented(id, .undo)): state.undone.append(id)
				default: break
				}
				return .none
			}
			.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
		}
	}

	@ObservableState
	fileprivate struct MixedSheetState {
		@Presents var immediate: PlayerDetailsFeature.State?
		@ObservationStateIgnored @QueuedPresentation var queued: PlayerDetailsFeature.State?
	}

	@CasePathable
	fileprivate enum MixedSheetAction {
		case immediate(PresentationAction<PlayerDetailsFeature.Action>)
		case queued(QueuedPresentationAction<PlayerDetailsFeature.Action>)
	}

	private struct MixedSheetView: View {
		@Bindable var store: Store<MixedSheetState, MixedSheetAction>
		let mounted: MountState

		var body: some View {
			Text("Sheets")
				.sheet(item: $store.scope(\.$immediate, action: \.immediate)) { child in
					Text("Immediate").onAppear { mounted.shown.insert(child.state.id) }
				}
				.sheet(item: $store.scope(\.$queued, action: \.queued)) { child in
					Text("Queued").onAppear { mounted.shown.insert(child.state.id) }
				}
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
		initialState: StreamPresentationQueue.State = .init(),
		clock: TestClock<Duration> = TestClock(),
		uuid: UUIDGenerator = .incrementing
	) -> StoreOf<StreamPresentationQueue> {
		Store(initialState: initialState) { StreamPresentationQueue() } withDependencies: {
			$0.uuid = uuid
			$0.continuousClock = clock
			$0.presentationClock = AnyClock(clock)
		}
	}

	private func withWindow<Root: View>(
		_ view: Root,
		perform: (UIHostingController<Root>) async throws -> Void
	) async throws {
		var connectedScene: UIWindowScene?
		try await eventually {
			connectedScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
			return connectedScene != nil
		}
		let scene = try #require(connectedScene)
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
