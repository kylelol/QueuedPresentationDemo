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
		var reenterAfterDismissal = false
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
				if state.queue.visibility == .awaitingDismissal {
					state.reenterAfterDismissal = true
					return .none
				}
				guard state.queue.visibility == .offscreen else { return .none }
				state.queue.visibility = .selected
				return .send(.queue(.resumeAdmissions))
			case .leave:
				state.reenterAfterDismissal = false
				guard state.queue.visibility == .selected else { return .none }
				state.queue.visibility = .awaitingDismissal
				let next = state.queue.mountedModalID.map(Queue.Action.dismissModal) ?? .endVisit
				return .merge(.send(.workspace(.library(.downloads(.visitEnded)))), .send(.queue(next)))
			case .queue(.finished) where state.queue.visibility == .awaitingDismissal && state.queue.mountedModalID == nil:
				return .send(.queue(.endVisit))
			case .queue(.endVisit) where state.reenterAfterDismissal:
				state.reenterAfterDismissal = false
				return .send(.enter)
			case .workspace, .queue:
				return .none
			}
		}
		.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
	}
}
