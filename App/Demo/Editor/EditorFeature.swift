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

	enum Action {
		case textChanged(UUID, String)
		case saveTapped(UUID)
		case cancelTapped(UUID)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			if case let .textChanged(id, text) = action, state.id == id, !state.closing {
				state.text = text
			}
			return .none
		}
	}
}

@Reducer
struct EditorFeature {
	struct Save: Equatable, Sendable {
		let requestID: UUID
		let text: String
	}

	@ObservableState
	struct State: Identifiable, Equatable {
		let owner: EditorOwner
		var id: UUID { owner.id }
		var savedText = ""
		@Presents var draft: EditorDraftFeature.State?
		var saveNotices: IdentifiedArrayOf<QueuedNotice> = []
		var saving: Save?
		var isIdle: Bool { draft == nil && saving == nil && saveNotices.isEmpty }
	}

	enum Action {
		case editTapped
		case draft(PresentationAction<EditorDraftFeature.Action>)
		case saveCompleted(UUID)
		case closing(UUID)
		case presentationEnded(UUID)
	}

	@Dependency(\.continuousClock) var clock
	@Dependency(\.uuid) var uuid

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .editTapped:
				if state.draft == nil, state.saving == nil {
					state.draft = EditorDraftFeature.State(id: uuid(), title: state.owner.name, text: state.savedText)
				}

			case let .draft(.presented(.saveTapped(id))):
				guard let draft = state.draft, draft.id == id, !draft.closing, state.saving == nil else { return .none }
				state.saving = Save(requestID: id, text: draft.text)
				state.draft = nil
				// The owner receives the acknowledgement after the draft is dismissed.
				return .run { [clock] send in
					try await clock.sleep(for: .milliseconds(100))
					await send(.saveCompleted(id))
				}

			case let .draft(.presented(.cancelTapped(id))):
				if let draft = state.draft, draft.id == id, !draft.closing { state.draft = nil }

			case let .saveCompleted(id):
				guard let save = state.saving, save.requestID == id else { return .none }
				state.savedText = save.text
				state.saving = nil
				let notice = QueuedNotice("\(state.owner.name) saved")
				state.saveNotices.append(notice)

			case let .closing(id):
				if state.draft?.id == id { state.draft?.closing = true }

			case let .presentationEnded(id):
				state.clearPresentation(id: id)

			case .draft:
				break
			}
			return .none
		}
		.ifLet(\.$draft, action: \.draft) { EditorDraftFeature() }
	}
}

extension EditorFeature.State {
	var ownedPresentations: [OwnedPresentation] {
		var items: [OwnedPresentation] = []
		if let draft { items.append(.init(id: draft.id, intent: .edit(owner))) }
		for notice in saveNotices {
			items.append(.init(id: notice.id, intent: .activity(notice.message)))
		}
		return items
	}

	mutating func clearPresentation(id: UUID) {
		if draft?.id == id { draft = nil }
		saveNotices.remove(id: id)
	}
}
