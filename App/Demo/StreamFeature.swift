import ComposableArchitecture
import Foundation

// Chat sits four scopes below the stream. Each parent composes only its own children.
@Reducer
struct StreamFeature {
	@ObservableState
	struct State: Identifiable, Equatable {
		var id: UUID { queue.streamID }
		var title = "Stream room"
		var hasVisited = false
		var player = PlayerFeature.State()
		var room = RoomFeature.State()
		var queue = PresentationQueueFeature.State()
		var unmountedDemoEditorID: EditorOwner.ID?
		var showsDemoEditor = false
		var editors: IdentifiedArrayOf<EditorFeature.State> = [
			EditorFeature.State(owner: EditorOwner(id: UUID(), name: "Editor A")),
			EditorFeature.State(owner: EditorOwner(id: UUID(), name: "Editor B"))
		]
	}

	enum Action {
		case firstVisit
		case player(PlayerFeature.Action)
		case room(RoomFeature.Action)
		case queue(PresentationQueueFeature.Action)
		case editors(IdentifiedActionOf<EditorFeature>)
		case removeEditor(UUID)
		case demo(Demo)

		enum Demo { case bothToasts, alertThenSheet, toastsThenSheet, queueEditors, delayedAttention, unmountedChild, mountDemoEditor }

		static func channel(_ action: ChannelFeature.Action) -> Self {
			.room(.conversation(.channel(action)))
		}
		static func chat(_ action: ChatFeature.Action) -> Self { .channel(.chat(action)) }
	}

	@Dependency(\.continuousClock) var clock
	@Dependency(\.uuid) var uuid

	var body: some ReducerOf<Self> {
		StreamPresentationBridge {
			Scope(state: \.player, action: \.player) { PlayerFeature() }
			Scope(state: \.room, action: \.room) { RoomFeature() }
			Scope(state: \.queue, action: \.queue) { PresentationQueueFeature() }
			streamReducer
				.forEach(\.editors, action: \.editors) { EditorFeature() }
		}
	}

	private var streamReducer: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .firstVisit:
				guard !state.hasVisited else { return .none }
				state.hasVisited = true
				return .send(.chat(.listenForSync))
			case let .queue(.delegate(.alertInteraction(id, response))):
				let chat = state.room.conversation.channel.chat
				switch response {
				case let .chat(action) where chat.alert?.id == id:
					return .send(.chat(.alert(.presented(action))))
				case let .unreadPrompt(action) where chat.unreadPrompt?.id == id:
					return .send(.chat(.unreadPrompt(.presented(action))))
				default:
					return .none
				}
			case let .removeEditor(id):
				state.editors.remove(id: id)
				return .none
			case .demo(.unmountedChild):
				if let previousID = state.unmountedDemoEditorID, let previous = state.editors[id: previousID] {
					guard previous.isIdle else { return .none }
					state.editors.remove(id: previousID)
				}
				// Each run starts with a new child whose view has never existed.
				let owner = EditorOwner(id: uuid(), name: "Demo editor")
				state.unmountedDemoEditorID = owner.id
				state.showsDemoEditor = false
				state.editors.append(EditorFeature.State(owner: owner))
				return .concatenate(
					.send(.editors(.element(id: owner.id, action: .editTapped))),
					.send(.channel(.queueThreeToasts))
				)
			case .demo(.mountDemoEditor):
				state.showsDemoEditor = true
				return .none
			case .demo(.queueEditors):
				// Recreate removed demo owners with fresh identities for the next run.
				for name in ["Editor A", "Editor B"] where !state.editors.contains(where: { $0.owner.name == name }) {
					state.editors.append(EditorFeature.State(owner: EditorOwner(id: uuid(), name: name)))
				}
				let regularEditors = state.editors.filter { $0.id != state.unmountedDemoEditorID }
				return .concatenate(regularEditors.map { .send(.editors(.element(id: $0.id, action: .editTapped))) })
			case .demo(.bothToasts):
				return .concatenate(.send(.chat(.syncCompleted)), .send(.channel(.messagePinned)))
			case .demo(.alertThenSheet):
				return .concatenate(.send(.chat(.disconnected)), .send(.player(.openDetails)))
			case .demo(.delayedAttention):
				return .run { [clock] send in
					try await clock.sleep(for: .seconds(5))
					await send(.player(.attentionRequired))
				}
			case .demo(.toastsThenSheet):
				// Simulate two status events followed by an independent urgent player event.
				return .concatenate(
					.send(.demo(.bothToasts)),
					.run { [clock] send in
						try await clock.sleep(for: .milliseconds(1500))
						await send(.player(.attentionRequired))
					}
				)
			default:
				return .none
			}
		}
	}
}

@Reducer
struct RoomFeature {
	@ObservableState
	struct State: Equatable { var conversation = ConversationFeature.State() }
	enum Action { case conversation(ConversationFeature.Action) }

	var body: some ReducerOf<Self> {
		Scope(state: \.conversation, action: \.conversation) { ConversationFeature() }
	}
}

@Reducer
struct ConversationFeature {
	@ObservableState
	struct State: Equatable { var channel = ChannelFeature.State() }
	enum Action { case channel(ChannelFeature.Action) }

	var body: some ReducerOf<Self> {
		Scope(state: \.channel, action: \.channel) { ChannelFeature() }
	}
}

@Reducer
struct ChannelFeature {
	@ObservableState
	struct State: Equatable {
		var chat = ChatFeature.State()
		@Presents var toast: QueuedNotice?
		var activities: IdentifiedArrayOf<QueuedNotice> = []

		var ownedPresentations: [OwnedPresentation] {
			var items: [OwnedPresentation] = []
			if let toast { items.append(.init(id: toast.id, intent: .messagePinned)) }
			items += activities.map { .init(id: $0.id, intent: .activity($0.message)) }
			return items
		}
	}

	enum Action {
		case chat(ChatFeature.Action)
		case messagePinned, queueThreeToasts
		case toast(PresentationAction<Never>)
		case presentationEnded(UUID)
	}

	var body: some ReducerOf<Self> {
		Scope(state: \.chat, action: \.chat) { ChatFeature() }
		Reduce { state, action in
			switch action {
			case .messagePinned:
				if state.toast == nil { state.toast = QueuedNotice("Message pinned to channel") }
			case .queueThreeToasts:
				for message in ["Draft saved", "Attachment uploaded", "Message sent"] {
					state.activities.append(QueuedNotice(message))
				}
			case let .presentationEnded(id):
				if state.toast?.id == id { state.toast = nil }
				state.activities.remove(id: id)
			case .chat, .toast:
				break
			}
			return .none
		}
		.ifLet(\.$toast, action: \.toast) { EmptyReducer<QueuedNotice, Never>() }
	}
}
