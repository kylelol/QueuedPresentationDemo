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

	@Dependency(\.dismiss) var dismiss

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			guard !state.closing else { return .none }
			switch action {
			case let .textChanged(text):
				state.text = text
				return .none
			case .cancelTapped:
				state.closing = true
				return .run { _ in await dismiss() }
			case .saveTapped:
				return .none
			}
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
		var isIdle: Bool { !$draft.hasRequest && saving == nil && !$saveToast.hasRequest }
	}

	enum Action {
		case editTapped
		case saveToast(QueuedPresentationAction<Never>)
		case draft(QueuedPresentationAction<EditorDraftFeature.Action>)
		case saveCompleted(UUID)
		case cancelDraft
	}

	@Dependency(\.continuousClock) var clock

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
				guard state.saving == nil else { return .none }
				state.$draft.request { [title = state.owner.name, text = state.savedText] id in
					EditorDraftFeature.State(id: id, title: title, text: text)
				}

			case let .draft(.presented(id, .saveTapped)):
				guard let draft = state.draft, draft.id == id, !draft.closing, state.saving == nil else { return .none }
				state.saving = Save(requestID: id, text: draft.text)
				state.$draft.remove(id)
				return .run { [clock] send in
					try await clock.sleep(for: .milliseconds(100))
					await send(.saveCompleted(id))
				}

			case let .saveCompleted(id):
				guard let save = state.saving, save.requestID == id else { return .none }
				state.savedText = save.text
				state.saving = nil
				state.$saveToast.append("\(state.owner.name) saved")

			case let .draft(.lifecycle(id, .dismissing)):
				state.$draft.update(id: id) { $0.closing = true }

			case .cancelDraft:
				state.$draft.cancelAll()

			case .draft, .saveToast:
				break
			}
			return .none
		}
	}
}
