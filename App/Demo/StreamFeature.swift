import ComposableArchitecture
import Foundation

// Chat sits four scopes below the stream. Each parent composes only its own children.
@Reducer
struct StreamFeature {
	@ObservableState
	struct State: Identifiable, Equatable {
		var id: UUID { queue.queueID }
		var title = "Stream room"
		var player = PlayerFeature.State()
		var room = RoomFeature.State()
		var queue = StreamPresentationQueue.State()
		var unmountedDemoEditorID: EditorOwner.ID?
		var showsDemoEditor = false
		var editors: IdentifiedArrayOf<EditorFeature.State> = [
			EditorFeature.State(owner: EditorOwner(id: UUID(), name: "Editor A")),
			EditorFeature.State(owner: EditorOwner(id: UUID(), name: "Editor B"))
		]
	}

	enum Action {
		case player(PlayerFeature.Action)
		case room(RoomFeature.Action)
		case queue(StreamPresentationQueue.Action)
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

	static var presentations: StreamPresentations<Self> {
		.init(
			.scope(state: \.player, action: \.player) { PlayerFeature() },
			.scope(state: \.room, action: \.room) { RoomFeature() },
			.forEach(\.editors, action: \.editors) { EditorFeature() }
		)
	}

	var body: some ReducerOf<Self> {
		WithPresentationQueue(state: \.queue, action: \.queue, presentations: Self.presentations) {
			streamReducer
		}
		.onChange(of: \.queue.visibility) { _, state in
			state.queue.visibility == .offscreen ? .send(.channel(.visitEnded)) : .none
		}
	}

	private var streamReducer: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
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
struct RoomFeature: QueuedPresentationProviding {
	@ObservableState
	struct State: Equatable { var conversation = ConversationFeature.State() }
	enum Action { case conversation(ConversationFeature.Action) }

	static var presentations: StreamPresentations<Self> {
		.scope(state: \.conversation, action: \.conversation) { ConversationFeature() }
	}

	var body: some ReducerOf<Self> {
		EmptyReducer().queuedPresentations(Self.presentations)
	}
}

@Reducer
struct ConversationFeature: QueuedPresentationProviding {
	@ObservableState
	struct State: Equatable { var channel = ChannelFeature.State() }
	enum Action { case channel(ChannelFeature.Action) }

	static var presentations: StreamPresentations<Self> {
		.scope(state: \.channel, action: \.channel) { ChannelFeature() }
	}

	var body: some ReducerOf<Self> {
		EmptyReducer().queuedPresentations(Self.presentations)
	}
}

@Reducer
struct ChannelFeature: QueuedPresentationProviding {
	struct ExampleToast: Equatable, Sendable {
		let placement: ToastPlacement
		let number: Int

		var title: String { "\(placement == .top ? "Top" : "Bottom") toast \(number)" }
	}

	@ObservableState
	struct State: Equatable {
		var chat = ChatFeature.State()
		var toastCounts: [ToastPlacement: Int] = [:]
		@ObservationStateIgnored @QueuedPresentation var exampleToast: ExampleToast?
		var lastToastLifecycle: QueuedPresentationLifecycle?
		@ObservationStateIgnored @QueuedPresentation var toast: String?
		@ObservationStateIgnored @QueuedPresentation var activityToast: String?
	}

	enum Action {
		case chat(ChatFeature.Action)
		case queueToast(ToastPlacement)
		case exampleToast(QueuedPresentationAction<Never>)
		case toast(QueuedPresentationAction<Never>)
		case activityToast(QueuedPresentationAction<Never>)
		case messagePinned, queueThreeToasts, visitEnded
	}

	static var presentations: StreamPresentations<Self> {
		.init(
			.scope(state: \.chat, action: \.chat) { ChatFeature() },
			.toast(\.$exampleToast, action: \.exampleToast, intent: { _, toast in .exampleToast(toast) }),
			.toast(\.$toast, action: \.toast, intent: .messagePinned),
			.toast(\.$activityToast, action: \.activityToast, intent: { _, message in .activity(message) })
		)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .queueToast(edge):
				state.toastCounts[edge, default: 0] += 1
				state.$exampleToast.append(ExampleToast(placement: edge, number: state.toastCounts[edge, default: 0]))
			case .messagePinned:
				state.$toast.request("Message pinned to channel")
			case .queueThreeToasts:
				for message in ["Draft saved", "Attachment uploaded", "Message sent"] {
					state.$activityToast.append(message)
				}
			case .visitEnded:
				state.toastCounts.removeAll()
				state.lastToastLifecycle = nil
			case let .toast(.lifecycle(_, phase)):
				state.lastToastLifecycle = phase == .ended(.offscreen) ? nil : phase
			case .chat, .activityToast, .exampleToast, .toast:
				break
			}
			return .none
		}
		.queuedPresentations(Self.presentations)
	}
}
