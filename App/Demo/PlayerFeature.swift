import ComposableArchitecture
import Foundation

@Reducer
struct PlayerFeature {
	@ObservableState
	struct State: Equatable {
		@Presents var details: PlayerDetailsFeature.State?

		var ownedPresentations: [OwnedPresentation] {
			guard let details else { return [] }
			if details.needsAttention { return [.init(id: details.id, intent: .playerNeedsAttention)] }
			return [.init(id: details.id, intent: .playerDetails)]
		}
	}

	enum Action {
		case openDetails, attentionRequired
		case details(PresentationAction<PlayerDetailsFeature.Action>)
		case presentationEnded(UUID)
	}

	@Dependency(\.uuid) var uuid

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .openDetails:
				if state.details == nil { state.details = .init(id: uuid()) }
			case .attentionRequired:
				if state.details == nil { state.details = .init(id: uuid()) }
				state.details?.needsAttention = true
			case .details(.presented(.close)):
				state.details = nil
			case let .presentationEnded(id):
				if state.details?.id == id { state.details = nil }
			case .details:
				break
			}
			return .none
		}
		.ifLet(\.$details, action: \.details) { PlayerDetailsFeature() }
	}
}

@Reducer
struct PlayerDetailsFeature {
	@ObservableState
	struct State: Equatable, Identifiable {
		let id: UUID
		var needsAttention = false
	}

	enum Action { case close }
	var body: some ReducerOf<Self> { EmptyReducer() }
}
