import ComposableArchitecture
import Foundation

struct ChatSyncClient: DependencyKey, Sendable {
	var waitForCompletion: @Sendable () async throws -> Void

	// Stand-in for a transport callback. Opening the stream starts one sync automatically.
	static let liveValue = Self {
		@Dependency(\.continuousClock) var clock
		try await clock.sleep(for: .seconds(6))
	}
	static let testValue = liveValue
}

extension DependencyValues {
	var chatSync: ChatSyncClient {
		get { self[ChatSyncClient.self] }
		set { self[ChatSyncClient.self] = newValue }
	}
}

@Reducer
struct ChatFeature {
	@ObservableState
	struct State: Equatable {
		let sessionID = UUID()
		@Presents var alert: AlertState<AlertAction>?
		@Presents var unreadPrompt: UnreadPrompt?
		@Presents var toast: QueuedNotice?
		var connected = true
		var retries = 0
		var syncCount = 0
		var unreadCount = 0
	}

	enum AlertAction: Equatable, Sendable { case retry }

	@ObservableState
	struct UnreadPrompt: Equatable, Identifiable {
		let id: UUID
		var count: Int
	}

	enum UnreadAction: Equatable, Sendable { case markAllRead }

	enum Action {
		case listenForSync, syncCompleted
		case disconnected, reconnected
		case messagesReceived(Int)
		case alert(PresentationAction<AlertAction>)
		case unreadPrompt(PresentationAction<UnreadAction>)
		case toast(PresentationAction<Never>)
		case presentationEnded(UUID)
	}

	@Dependency(\.chatSync) var sync
	@Dependency(\.uuid) var uuid
	private struct SyncID: Hashable { let sessionID: UUID }

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .listenForSync:
				return .run { [sync] send in
					try await sync.waitForCompletion()
					await send(.syncCompleted)
				}
				.cancellable(id: SyncID(sessionID: state.sessionID), cancelInFlight: true)
			case .syncCompleted:
				state.syncCount += 1
				if state.toast == nil { state.toast = QueuedNotice("Chat is up to date") }
			case .disconnected:
				state.connected = false
				if state.alert == nil {
					state.alert = AlertState {
						TextState("Reconnect chat?")
					} actions: {
						ButtonState(action: .retry) { TextState("Retry") }
						ButtonState(role: .cancel) { TextState("Later") }
					} message: {
						TextState("The stream is still playing. Retry to rejoin the conversation.")
					}
				}
			case .reconnected:
				state.connected = true
				state.alert = nil
			case let .messagesReceived(count):
				guard count > 0 else { return .none }
				state.unreadCount += count
				if state.unreadPrompt == nil {
					state.unreadPrompt = UnreadPrompt(id: uuid(), count: state.unreadCount)
				} else {
					let total = state.unreadCount
					state.unreadPrompt?.count = total
				}
			case .unreadPrompt(.presented(.markAllRead)):
				state.unreadCount = 0
				state.unreadPrompt = nil
			case .alert(.presented(.retry)):
				state.connected = true
				state.retries += 1
			case let .presentationEnded(id):
				state.clearPresentation(id: id)
			case .alert, .unreadPrompt, .toast:
				break
			}
			return .none
		}
		.ifLet(\.$alert, action: \.alert)
		.ifLet(\.$unreadPrompt, action: \.unreadPrompt) { EmptyReducer<UnreadPrompt, UnreadAction>() }
		.ifLet(\.$toast, action: \.toast) { EmptyReducer<QueuedNotice, Never>() }
	}
}

extension ChatFeature.State {
	var ownedPresentations: [OwnedPresentation] {
		[
			alert.map { OwnedPresentation(id: $0.id, intent: .reconnectChat) },
			unreadPrompt.map { OwnedPresentation(id: $0.id, intent: .reviewUnreadMessages) },
			toast.map { OwnedPresentation(id: $0.id, intent: .chatSynced) }
		].compactMap { $0 }
	}

	mutating func clearPresentation(id: UUID) {
		if alert?.id == id { alert = nil }
		if unreadPrompt?.id == id { unreadPrompt = nil }
		if toast?.id == id { toast = nil }
	}
}
