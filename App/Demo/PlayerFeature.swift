import ComposableArchitecture
import Foundation

@Reducer
struct PlayerFeature: QueuedPresentationProviding {
	@ObservableState
	struct State: Equatable {
		@ObservationStateIgnored @QueuedPresentation var details: PlayerDetailsFeature.State?
	}

	enum Action {
		case openDetails, attentionRequired
		case details(QueuedPresentationAction<PlayerDetailsFeature.Action>)
	}

	static var presentations: StreamPresentations<Self> {
		.sheet(\.$details, action: \.details, intent: { _, details in
			details.needsAttention ? .playerNeedsAttention : .playerDetails
		}) { PlayerDetailsFeature() }
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .openDetails:
				state.$details.request { id in PlayerDetailsFeature.State(id: id) }
			case .attentionRequired:
				if let entry = state.$details.entries.first {
					state.$details.set(\.needsAttention, to: true, id: entry.id)
				} else {
					state.$details.request { id in PlayerDetailsFeature.State(id: id, needsAttention: true) }
				}
			case .details:
				break
			}
			return .none
		}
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
	@Dependency(\.dismiss) var dismiss

	var body: some ReducerOf<Self> {
		Reduce { _, action in
			switch action {
			case .close:
				return .run { [dismiss] _ in await dismiss() }
			}
		}
	}
}
