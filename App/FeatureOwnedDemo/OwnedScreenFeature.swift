import ComposableArchitecture

typealias LibraryPresentations<Feature: Reducer> = PresentationDeclarations<Feature, WorkspaceNotice>

@Reducer
struct OwnedScreenFeature {
	typealias Queue = PresentationQueueFeature<WorkspaceNotice>

	@ObservableState
	struct State: Equatable {
		let name: String
		var workspace = OwnedWorkspaceFeature.State()
		var queue = Queue.State(visibility: .offscreen)
	}

	enum Action {
		case enter, leave
		case workspace(OwnedWorkspaceFeature.Action)
		case queue(Queue.Action)
	}

	static var presentations: LibraryPresentations<Self> {
		.scope(state: \.workspace, action: \.workspace) { OwnedWorkspaceFeature() }
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .enter:
				guard state.queue.visibility == .offscreen else { return .none }
				state.queue.visibility = .selected
				return .send(.queue(.resumeAdmissions))
			case .leave:
				guard state.queue.visibility == .selected else { return .none }
				state.queue.visibility = .awaitingDismissal
				return .merge(.send(.workspace(.library(.downloads(.visitEnded)))), .send(.queue(.endVisit)))
			case .workspace, .queue:
				return .none
			}
		}
		.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
	}
}
