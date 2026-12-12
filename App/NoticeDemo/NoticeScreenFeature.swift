import ComposableArchitecture
import Foundation

@Reducer
struct NoticeScreenFeature {
	typealias Queue = PresentationQueueFeature<WorkspaceNotice>

	@ObservableState
	struct State: Equatable {
		let name: String
		var workspace: NoticeWorkspaceFeature.State
		var queue: Queue.State
		var visitID: UUID?
		var reenterAfterDismissal = false
		var history: [DownloadActivity] = []

		init(name: String) {
			self.name = name
			let queue = Queue.State(visibility: .offscreen)
			self.queue = queue
			// The rows bind their readers during initialization, before the first action.
			self.workspace = withDependencies {
				$0.notices = .liveValue.reading(SharedReader(queue.$inlineGrants))
			} operation: {
				NoticeWorkspaceFeature.State()
			}
		}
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
		Scope(state: \.queue, action: \.queue) { Queue() }
		Scope(state: \.workspace, action: \.workspace) { NoticeWorkspaceFeature() }
			.transformDependency(\.notices) { $0 = currentVisit.value?.client ?? .liveValue }
		Reduce { state, action in
			switch action {
			case .enter:
				if state.queue.visibility == .awaitingDismissal {
					state.reenterAfterDismissal = true
					return .none
				}
				guard state.visitID == nil else { return .none }
				let visit = NoticeVisit(grants: SharedReader(state.queue.$inlineGrants))
				let id = uuid()
				currentVisit.setValue(visit)
				state.visitID = id
				state.queue.visibility = .selected
				return .run { send in
					for await command in visit.commands { await send(.received(visit: id, command)) }
				}

			case .leave:
				state.reenterAfterDismissal = false
				guard state.visitID != nil else { return .none }
				currentVisit.value?.close()
				currentVisit.setValue(nil)
				state.visitID = nil
				state.queue.visibility = .awaitingDismissal
				return .send(.queue(state.queue.mountedModalID.map(Queue.Action.dismissModal) ?? .endVisit))

			case .queue(.finished) where state.queue.visibility == .awaitingDismissal && state.queue.mountedModalID == nil:
				return .send(.queue(.endVisit))

			case .queue(.endVisit) where state.reenterAfterDismissal:
				state.reenterAfterDismissal = false
				return .send(.enter)

			case let .received(visit, command):
				guard state.visitID == visit else { return .none }
				switch command {
				case let .submit(id, notice, site):
					if notice == .offline || notice == .activityHistory, state.queue.outstanding(notice) != nil {
						currentVisit.value?.resolve(id, with: .ended(.withdrawn))
						return .none
					}
					if case .downloadFailed = notice {
						state.history.append(DownloadActivity(id: uuid(), message: notice.title))
					}
					return .send(.queue(.submit(id: id, intent: notice, source: site)))
				case let .withdraw(id):
					return .send(.queue(.withdraw(id: id)))
				case .clearOffline:
					return .send(.queue(.command(.withdraw(.offline))))
				}

			case let .retry(id):
				guard let toast = state.queue.activeToasts[.bottom], toast.id == id,
					  state.queue.displayedToasts.contains(id), case let .downloadFailed(file) = toast.intent
				else { return .none }
				state.history.append(DownloadActivity(id: uuid(), message: "Retried \(file)"))
				currentVisit.value?.resolve(id, with: .retryTapped)
				return .send(.queue(.finished(id)))

			case let .queue(.delegate(.requestEnded(id, reason))):
				currentVisit.value?.resolve(id, with: .ended(reason))
				return .none

			case .workspace, .queue:
				return .none
			}
		}
	}
}
