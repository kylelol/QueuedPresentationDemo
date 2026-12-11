import ComposableArchitecture
import Foundation

@Reducer
struct NoticeScreenFeature {
	typealias Queue = PresentationQueueFeature<WorkspaceNotice>

	@ObservableState
	struct State: Equatable {
		let name: String
		var workspace = NoticeWorkspaceFeature.State()
		var queue = Queue.State(visibility: .offscreen)
		var visitID: UUID?
		var history: [Activity] = []
	}

	struct Activity: Equatable, Identifiable {
		let id: UUID
		let message: String
	}

	enum Action {
		case enter, leave
		case workspace(NoticeWorkspaceFeature.Action)
		case received(visit: UUID, NoticeVisit.Command)
		case queue(Queue.Action)
		case retry(UUID)
	}

	// This instance belongs to this screen's store. Continuations never enter reducer state.
	private let currentVisit = LockIsolated<NoticeVisit?>(nil)
	@Dependency(\.uuid) var uuid

	var body: some ReducerOf<Self> {
		Scope(state: \.workspace, action: \.workspace) { NoticeWorkspaceFeature() }
			.transformDependency(\.notices) { $0 = currentVisit.value?.client ?? .liveValue }
		Reduce { state, action in
			switch action {
			case .enter:
				guard state.visitID == nil else { return .none }
				let visit = NoticeVisit()
				let id = uuid()
				currentVisit.setValue(visit)
				state.visitID = id
				state.queue.visibility = .selected
				return .run { send in
					for await command in visit.commands { await send(.received(visit: id, command)) }
				}

			case .leave:
				guard state.visitID != nil else { return .none }
				currentVisit.value?.close()
				currentVisit.setValue(nil)
				state.visitID = nil
				state.queue.visibility = .awaitingDismissal
				return Queue()._reduce(into: &state.queue, action: .endVisit).map(Action.queue)

			case .workspace:
				return .none

			case let .received(visit, command):
				guard state.visitID == visit else { return .none }
				switch command {
				case let .submit(id, notice, site):
					if notice == .offline || notice == .activityHistory, state.queue.outstanding(notice) != nil {
						currentVisit.value?.resolve(id, with: .ended(.withdrawn))
						return .none
					}
					if case .downloadFailed = notice {
						state.history.append(Activity(id: uuid(), message: notice.title))
					}
					return schedule(in: &state) { Queue().submit(notice, id: id, source: site, in: &$0) }
				case let .withdraw(id):
					return schedule(in: &state) { Queue().withdraw([id], in: &$0) }
				case .clearOffline:
					guard let id = state.queue.outstanding(.offline)?.id else { return .none }
					return schedule(in: &state) { Queue().withdraw([id], in: &$0) }
				}

			case let .retry(id):
				guard let toast = state.queue.activeToasts[.bottom], toast.id == id,
					  state.queue.displayedToasts.contains(id), case let .downloadFailed(file) = toast.intent
				else { return .none }
				state.history.append(Activity(id: uuid(), message: "Retried \(file)"))
				currentVisit.value?.resolve(id, with: .retryTapped)
				return schedule(in: &state) { Queue()._reduce(into: &$0, action: .finished(id)) }

			case let .queue(action):
				guard state.visitID != nil else { return .none }
				return schedule(in: &state) { Queue()._reduce(into: &$0, action: action) }
			}
		}
	}

	/// Timeouts, expiry and dismissal all end the specific request that was waiting for a reply.
	private func schedule(in state: inout State, _ update: (inout Queue.State) -> Effect<Queue.Action>) -> Effect<Action> {
		let previousCount = state.queue.events.count
		let effect = update(&state.queue)
		for event in state.queue.events.dropFirst(previousCount) {
			if case let .ended(reason) = event.phase.lifecycle {
				currentVisit.value?.resolve(event.request.id, with: .ended(reason))
			}
		}
		return effect.map(Action.queue)
	}
}
