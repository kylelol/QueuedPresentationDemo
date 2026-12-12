import ComposableArchitecture
import Foundation

// Four ordinary child scopes: screen → workspace → library → downloads → row.
@Reducer
struct NoticeWorkspaceFeature {
	@ObservableState struct State: Equatable { var library = NoticeLibraryFeature.State() }
	enum Action { case library(NoticeLibraryFeature.Action) }
	var body: some ReducerOf<Self> {
		Scope(state: \.library, action: \.library) { NoticeLibraryFeature() }
	}
}

@Reducer
struct NoticeLibraryFeature {
	@ObservableState struct State: Equatable {
		var downloads = NoticeDownloadsFeature.State()
		var isOnline = true
		@SharedReader var header: WorkspaceNotice?

		init() {
			@Dependency(\.notices) var notices
			self._header = notices.message(WorkspaceNotice.header)
		}
	}
	enum Action {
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
				if state.isOnline { notices.clearOffline() } else { notices.post(.offline) }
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
	}
	enum Action { case rows(IdentifiedActionOf<NoticeDownloadRow>) }
	var body: some ReducerOf<Self> {
		EmptyReducer().forEach(\.rows, action: \.rows) { NoticeDownloadRow() }
	}
}

@Reducer
struct NoticeDownloadRow {
	@ObservableState struct State: Equatable, Identifiable {
		let id: String
		var retries = 0
		var checks = 0
		@SharedReader var message: WorkspaceNotice?

		init(id: String) {
			@Dependency(\.notices) var notices
			self.id = id
			self._message = notices.message(WorkspaceNotice.row(id))
		}
	}
	enum Action: Equatable { case checkFile, failed, delayedFailure, retryTapped }
	@Dependency(\.notices) var notices
	@Dependency(\.continuousClock) var clock

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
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
