import ComposableArchitecture
import Foundation

struct EditorOwner: Identifiable, Equatable, Sendable {
	let id: UUID
	let name: String
}

@Reducer
struct EditorDraftFeature {
	@ObservableState
	struct State: Identifiable, Equatable {
		let id: UUID
		let title: String
		var text: String
		var closing = false
	}

	enum Action: Equatable {
		case textChanged(String)
		case saveTapped, cancelTapped
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			if case let .textChanged(text) = action, !state.closing {
				state.text = text
			}
			return .none
		}
	}
}

@Reducer
struct EditorFeature: QueuedPresentationProviding {
	struct Save: Equatable, Sendable {
		let requestID: UUID
		let text: String
	}

	@ObservableState
	struct State: Identifiable, Equatable {
		let owner: EditorOwner
		var id: UUID { owner.id }
		var savedText = ""
		@ObservationStateIgnored @QueuedPresentation var draft: EditorDraftFeature.State?
		@ObservationStateIgnored @QueuedPresentation var saveToast: String?
		var saving: Save?
		var isIdle: Bool { $draft.entries.isEmpty && saving == nil && $saveToast.entries.isEmpty }
	}

	enum Action {
		case editTapped
		case saveToast(QueuedPresentationAction<Never>)
		case draft(QueuedPresentationAction<EditorDraftFeature.Action>)
		case saveCompleted(UUID)
		case cancelRequest(UUID)
	}

	@Dependency(\.continuousClock) var clock
	@Dependency(\.uuid) var uuid

	static var presentations: StreamPresentations<Self> {
		.init(
			.toast(\.$saveToast, action: \.saveToast, intent: { _, message in .activity(message) }),
			.sheet(\.$draft, action: \.draft, intent: { editor, _ in .edit(editor.owner) }) { EditorDraftFeature() }
		)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .editTapped:
				guard state.$draft.entries.isEmpty, state.saving == nil else { return .none }
				let id = uuid()
				state.$draft.request(id: id, .init(id: id, title: state.owner.name, text: state.savedText))

			case let .draft(.presented(id, .saveTapped)):
				guard let draft = state.draft, draft.id == id, !draft.closing, state.saving == nil else { return .none }
				state.saving = Save(requestID: id, text: draft.text)
				state.$draft.remove(id)
				return .run { [clock] send in
					try await clock.sleep(for: .milliseconds(100))
					await send(.saveCompleted(id))
				}

			case let .draft(.presented(id, .cancelTapped)):
				guard state.draft?.closing == false else { return .none }
				state.$draft.remove(id)

			case let .saveCompleted(id):
				guard let save = state.saving, save.requestID == id else { return .none }
				state.savedText = save.text
				state.saving = nil
				state.$saveToast.append("\(state.owner.name) saved")

			case let .draft(.lifecycle(id, .dismissing)):
				state.$draft.update(id: id) { $0.closing = true }

			case let .cancelRequest(id):
				state.$draft.remove(id)

			case .draft, .saveToast:
				break
			}
			return .none
		}
		.queuedPresentations(Self.presentations)
	}
}
