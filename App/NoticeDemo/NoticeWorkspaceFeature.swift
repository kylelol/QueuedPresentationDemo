import ComposableArchitecture
import Foundation

protocol NoticeSlotAction {
	static func notice(_ event: NoticeQueue.SlotEvent) -> Self
}

// Four ordinary child scopes: screen → workspace → library → downloads → row.
@Reducer
struct NoticeWorkspaceFeature {
	@ObservableState struct State: Equatable {
		var library = NoticeLibraryFeature.State()
		@ObservationStateIgnored @NoticeSlot(.toast(.top)) var top: WorkspaceNotice?
		@ObservationStateIgnored @NoticeSlot(.toast(.center)) var center: WorkspaceNotice?
		@ObservationStateIgnored @NoticeSlot(.toast(.bottom)) var bottom: WorkspaceNotice?
		@ObservationStateIgnored @NoticeSlot(.overlayAlert) var history: WorkspaceNotice?
		@ObservationStateIgnored @NoticeSlot(.sheet) var sheet: WorkspaceNotice?
	}
	enum Action: NoticeSlotAction {
		case library(NoticeLibraryFeature.Action)
		case notice(NoticeQueue.SlotEvent)
	}
	@Dependency(\.notices) var notices
	var body: some ReducerOf<Self> {
		Scope(state: \.library, action: \.library) { NoticeLibraryFeature() }
		Reduce { _, action in
			if case let .notice(event) = action { notices.report(event) }
			return .none
		}
	}
}

@Reducer
struct NoticeLibraryFeature {
	@ObservableState struct State: Equatable {
		var downloads = NoticeDownloadsFeature.State()
		var isOnline = true
		@ObservationStateIgnored @NoticeSlot(.inline(WorkspaceNotice.header)) var header: WorkspaceNotice?
	}
	enum Action: NoticeSlotAction {
		case notice(NoticeQueue.SlotEvent)
		case downloads(NoticeDownloadsFeature.Action)
		case connectionToggled, urgentUpdate, showHistory
		case example(LibraryExample)
	}
	@Dependency(\.notices) var notices

	var body: some ReducerOf<Self> {
		Scope(state: \.downloads, action: \.downloads) { NoticeDownloadsFeature() }
		Reduce { state, action in
			switch action {
			case .connectionToggled:
				state.isOnline.toggle()
				notices.connectionChanged(state.isOnline)
			case let .notice(event): notices.report(event)
			case .urgentUpdate: notices.post(.urgentUpdate)
			case .showHistory: notices.post(.activityHistory)
			case .example(.threeAtOnce):
				for toast in LibraryToast.simultaneous { notices.post(.exampleToast(toast)) }
			case .example(.threeInOrder):
				for toast in LibraryToast.sequential { notices.post(.exampleToast(toast)) }
			case let .example(.thenSheet(first)):
				switch first {
				case .toast: notices.post(.exampleToast(.beforeSheet))
				case .history: notices.post(.activityHistory)
				}
				notices.post(.exampleSheet(after: first))
			case .downloads: break
			}
			return .none
		}
	}
}

@Reducer
struct NoticeDownloadsFeature {
	@ObservableState struct State: Equatable {
		var rows: IdentifiedArrayOf<NoticeDownloadRow.State> = [
			.init(id: "Field notes.pdf"), .init(id: "Trail map.pdf")
		]
		@ObservationStateIgnored @NoticeSlot(.inline(WorkspaceNotice.tip)) var tip: WorkspaceNotice?
		var lastTipOutcome: NoticeOutcome?
	}
	enum Action: NoticeSlotAction {
		case rows(IdentifiedActionOf<NoticeDownloadRow>)
		case queueTip, tipEnded(NoticeOutcome)
		case notice(NoticeQueue.SlotEvent)
	}
	@Dependency(\.notices) var notices

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .queueTip:
				return .run { [notices] send in
					let result = await notices.request(.downloadTip)
					guard !Task.isCancelled, result != .ended(.offscreen) else { return }
					await send(.tipEnded(result))
				}
			case let .tipEnded(result): state.lastTipOutcome = result
			case let .notice(event): notices.report(event)
			case .rows: break
			}
			return .none
		}
		.forEach(\.rows, action: \.rows) { NoticeDownloadRow() }
	}
}

@Reducer
struct NoticeDownloadRow {
	@ObservableState struct State: Equatable, Identifiable {
		let id: String
		var retries = 0
		var checks = 0
		@ObservationStateIgnored @NoticeSlot var message: WorkspaceNotice?

		init(id: String) {
			self.id = id
			self._message = NoticeSlot(.inline(WorkspaceNotice.row(id)))
		}
	}
	enum Action: Equatable, NoticeSlotAction {
		case checkFile, failed, delayedFailure, retryTapped
		case notice(NoticeQueue.SlotEvent)
	}
	@Dependency(\.notices) var notices
	@Dependency(\.continuousClock) var clock

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .notice(event):
				notices.report(event)
				return .none
			case .checkFile:
				state.checks += 1
				notices.post(.fileChecked(file: state.id, number: state.checks))
				return .none
			case .failed, .delayedFailure:
				return .run { [file = state.id, notices, clock] send in
					if action == .delayedFailure { try await clock.sleep(for: .seconds(3)) }
					if await notices.request(.downloadFailed(file: file)) == .retryTapped {
						await send(.retryTapped)
					}
				}
			case .retryTapped:
				state.retries += 1
				return .none
			}
		}
	}
}
