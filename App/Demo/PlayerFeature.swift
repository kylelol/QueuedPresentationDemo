import ComposableArchitecture
import Foundation

@Reducer
struct PlayerFeature {
	@ObservableState
	struct State: Equatable {
		@ObservationStateIgnored @QueuedPresentation var details: PlayerDetailsFeature.State?
	}

	enum Action {
		case openDetails, attentionRequired
		case details(QueuedPresentationAction<PlayerDetailsFeature.Action>)
	}

	@Dependency(\.uuid) var uuid

	var body: StreamQueuedReducer<Self> {
		StreamQueuedReducer<Self> { state, action in
			switch action {
			case .openDetails:
				guard state.$details.entries.isEmpty else { return .none }
				let id = uuid()
				state.$details.request(id: id, .init(id: id))
			case .attentionRequired:
				if let entry = state.$details.entries.first {
					state.$details.set(\.needsAttention, to: true, id: entry.id)
				} else {
					let id = uuid()
					state.$details.request(id: id, .init(id: id, needsAttention: true))
				}
			case let .details(.presented(id, .close)):
				state.$details.remove(id)
			case .details:
				break
			}
			return .none
		}
		.queuedPresentation(\.$details, action: \.details, intent: { _, details in
			details.needsAttention ? .playerNeedsAttention : .playerDetails
		}) { PlayerDetailsFeature() }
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
