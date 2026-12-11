import ComposableArchitecture
import Foundation

struct ChatSyncClient: DependencyKey, Sendable {
	var waitForCompletion: @Sendable () async throws -> Void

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
struct ChatFeature: QueuedPresentationProviding {
	struct SyncToast: Equatable {
		let message: String
	}

	@ObservableState
	struct State: Equatable {
		let sessionID = UUID()
		@ObservationStateIgnored @QueuedPresentation var alert: AlertState<AlertAction>?
		@ObservationStateIgnored @QueuedPresentation var unreadPrompt: UnreadPrompt?
		@ObservationStateIgnored @QueuedPresentation var toast: SyncToast?
		var connected = true
		var retries = 0
		var syncCount = 0
		var unreadCount = 0
	}

	enum AlertAction: Equatable, Sendable { case retry }

	struct UnreadPrompt: Equatable, Identifiable {
		let id: UUID
		var count: Int
	}

	enum UnreadAction: Equatable, Sendable { case markAllRead }

	enum Action {
		case toast(QueuedPresentationAction<Never>)
		case listenForSync, syncCompleted
		case disconnected, reconnected
		case messagesReceived(Int)
		case alert(QueuedPresentationAction<AlertAction>)
		case unreadPrompt(QueuedPresentationAction<UnreadAction>)
	}

	@Dependency(\.chatSync) var sync
	@Dependency(\.uuid) var uuid
	private struct SyncID: Hashable { let sessionID: UUID }

	static var presentations: StreamPresentations<Self> {
		.init(
			.toast(\.$toast, action: \.toast, intent: .chatSynced),
			.alert(\.$alert, action: \.alert, intent: .reconnectChat, response: \.chat),
			.overlayAlert(\.$unreadPrompt, action: \.unreadPrompt, intent: .reviewUnreadMessages, response: \.unreadPrompt)
		)
	}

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
				state.$toast.request(SyncToast(message: "Chat is up to date"))
			case .disconnected:
				state.connected = false
				if state.$alert.entries.isEmpty {
					let alert = AlertState<AlertAction> {
						TextState("Reconnect chat?")
					} actions: {
						ButtonState(action: .retry) { TextState("Retry") }
						ButtonState(role: .cancel) { TextState("Later") }
					} message: {
						TextState("The stream is still playing. Retry to rejoin the conversation.")
					}
					state.$alert.request(id: alert.id, alert)
				}
			case .reconnected:
				state.connected = true
				if let id = state.$alert.entries.first?.id { state.$alert.remove(id) }
			case let .messagesReceived(count):
				guard count > 0 else { return .none }
				state.unreadCount += count
				let total = state.unreadCount
				if let id = state.$unreadPrompt.entries.first?.id {
					state.$unreadPrompt.set(\.count, to: total, id: id)
				} else {
					let prompt = UnreadPrompt(id: uuid(), count: total)
					state.$unreadPrompt.request(id: prompt.id, prompt)
				}
			case .unreadPrompt(.presented(_, .markAllRead)):
				state.unreadCount = 0
			case .alert(.presented(_, .retry)):
				state.connected = true
				state.retries += 1
			case .alert, .unreadPrompt, .toast:
				break
			}
			return .none
		}
		.queuedPresentations(Self.presentations)
	}
}
