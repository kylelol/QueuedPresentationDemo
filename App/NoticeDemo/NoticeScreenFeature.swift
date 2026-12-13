import ComposableArchitecture
import Foundation

@Reducer
struct NoticeScreenFeature {
	typealias Queue = NoticeQueue

	@ObservableState
	struct State: Equatable {
		let name: String
		var workspace: NoticeWorkspaceFeature.State
		var queue = Queue.State(visibility: .offscreen)
		var visitID: UUID?
		var reenterAfterDismissal = false
		var history: [DownloadActivity] = []
		@Shared var grants: NoticeGrants

		init(name: String) {
			self.name = name
			let grants = Shared<NoticeGrants>(value: [:])
			self._grants = grants
			self.workspace = withDependencies {
				$0.notices = .liveValue.reading(SharedReader(grants))
			} operation: {
				NoticeWorkspaceFeature.State()
			}
		}

		// Publish a read-only projection. The scheduler retains outgoing requests until exit completes.
		mutating func publishGrants() {
			var next: NoticeGrants = [:]
			func include(_ request: Queue.Request, turnID: UUID? = nil) {
				guard queue.exiting[request.id] == nil, queue.dismissingModalID != request.id else { return }
				let turn = Queue.Turn(requestID: request.id, id: turnID ?? request.id)
				next[request.kind] = NoticeGrant(turn: turn, value: request.intent)
			}
			if queue.visibility == .selected {
				for toast in queue.activeToasts.values { include(toast) }
				for grant in queue.inlineGrants.values { include(grant.request, turnID: grant.id) }
				if let modal = queue.activeModal { include(modal) }
			}
			if grants != next { $grants.withLock { $0 = next } }
		}
	}

	enum Action {
		case enter, leave
		case workspace(NoticeWorkspaceFeature.Action)
		case received(visit: UUID, NoticeVisit.Command)
		case queue(Queue.Action)
	}

	private let currentVisit = LockIsolated<NoticeVisit?>(nil)
	@Dependency(\.uuid) var uuid

	var body: some ReducerOf<Self> {
		Scope(state: \.queue, action: \.queue) { Queue() }
		Scope(state: \.workspace, action: \.workspace) { NoticeWorkspaceFeature() }
			.transformDependency(\.notices) { $0 = currentVisit.value?.client ?? .liveValue }
		Reduce { state, action in
			if case .queue = action { state.publishGrants() }
			switch action {
			case .enter:
				if state.queue.visibility == .awaitingDismissal {
					state.reenterAfterDismissal = true
					return .none
				}
				guard state.visitID == nil else { return .none }
				let visit = NoticeVisit(grants: SharedReader(state.$grants))
				let id = uuid()
				currentVisit.setValue(visit)
				state.visitID = id
				state.queue.visibility = .selected
				return .run { send in
					for await command in visit.commands { await send(.received(visit: id, command)) }
				}

			case .leave:
				state.reenterAfterDismissal = false
				guard state.queue.visibility == .selected else { return .none }
				// Keep the channel alive until the native sheet reports onDismiss.
				state.queue.visibility = .awaitingDismissal
				return .send(.queue(state.queue.mountedModalID.map(Queue.Action.dismissModal) ?? .endVisit))

			case .queue(.finished) where state.queue.visibility == .awaitingDismissal && state.queue.mountedModalID == nil:
				return .send(.queue(.endVisit))

			case .queue(.endVisit):
				guard state.queue.visibility == .offscreen else { return .none }
				currentVisit.value?.close()
				currentVisit.setValue(nil)
				state.visitID = nil
				guard state.reenterAfterDismissal else { return .none }
				state.reenterAfterDismissal = false
				return .send(.enter)

			case let .received(visit, command):
				guard state.visitID == visit else { return .none }
				switch command {
				case let .slot(event):
					return .send(.queue(.slot(event)))
				case _ where state.queue.visibility != .selected:
					return .none
				case let .post(notice, site):
					return .send(.queue(.command(.submit([notice], source: site))))
				case let .request(id, notice, site):
					if case .downloadFailed = notice {
						state.history.append(DownloadActivity(id: uuid(), message: notice.title))
					}
					return .send(.queue(.submit(id: id, intent: notice, source: site)))
				case let .connectionChanged(online, site):
					return .send(.queue(.command(online ? .withdraw(.offline) : .submit([.offline], source: site))))
				}

			case let .queue(.delegate(.requestEnded(id, reason, response))):
				let retry = reason == .dismissed && response == .retryTapped
				let notice = currentVisit.value?.resolve(id, with: retry ? .retryTapped : .ended(reason))
				if retry, case let .downloadFailed(file) = notice {
					state.history.append(DownloadActivity(id: uuid(), message: "Retried \(file)"))
				}
				return .none

			case .workspace, .queue:
				return .none
			}
		}
	}
}
