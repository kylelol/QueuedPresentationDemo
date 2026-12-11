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
	}
	enum Action {
		case downloads(NoticeDownloadsFeature.Action)
		case connectionToggled, urgentUpdate, showHistory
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
	}
	enum Action: Equatable { case failed, delayedFailure, retryTapped }
	@Dependency(\.notices) var notices
	@Dependency(\.continuousClock) var clock

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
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
