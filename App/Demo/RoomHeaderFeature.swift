import ComposableArchitecture

@Reducer
struct RoomHeaderFeature: QueuedPresentationProviding {
	enum Notice: Equatable, Sendable {
		case offline, mention

		var title: String {
			switch self {
			case .offline: "You’re offline"
			case .mention: "You were mentioned"
			}
		}
	}

	@ObservableState
	struct State: Equatable {
		var isOnline = true
		var mentionsRead = 0
		@ObservationStateIgnored @QueuedPresentation var notice: Notice?
	}

	enum NoticeAction: Equatable { case acknowledge }

	enum Action {
		case connectionChanged(isOnline: Bool)
		case mentionReceived
		case notice(QueuedPresentationAction<NoticeAction>)
	}

	static var presentations: StreamPresentations<Self> {
		.inline(\.$notice, action: \.notice, intent: { _, notice in .headerNotice(notice) })
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .connectionChanged(isOnline):
				guard state.isOnline != isOnline else { return .none }
				state.isOnline = isOnline
				if !isOnline {
					state.$notice.append(.offline)
				} else if let offline = state.$notice.entries.first(where: { $0.request == .offline }) {
					// Connectivity can recover while another notice has the header.
					state.$notice.remove(offline.id)
				}

			case .mentionReceived:
				state.$notice.append(.mention)

			case let .notice(.presented(id, .acknowledge)):
				guard state.$notice[active: id] == .mention else { return .none }
				state.mentionsRead += 1
				state.$notice.remove(id)

			case .notice:
				break
			}
			return .none
		}
	}
}
