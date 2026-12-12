import ComposableArchitecture
import Foundation

// The same four scopes as NoticeWorkspaceFeature. Each parent registers its own children.
@Reducer
struct OwnedWorkspaceFeature: QueuedPresentationProviding {
	@ObservableState struct State: Equatable { var library = OwnedLibraryFeature.State() }
	enum Action { case library(OwnedLibraryFeature.Action) }

	static var presentations: LibraryPresentations<Self> {
		.scope(state: \.library, action: \.library) { OwnedLibraryFeature() }
	}
}

@Reducer
struct OwnedLibraryFeature: QueuedPresentationProviding {
	@ObservableState struct State: Equatable {
		var downloads = OwnedDownloadsFeature.State()
		var isOnline = true
		@ObservationStateIgnored @QueuedPresentation var header: WorkspaceNotice?
		@ObservationStateIgnored @QueuedPresentation var historyTitle: String?
		@ObservationStateIgnored @QueuedPresentation var toast: LibraryToast?
		@ObservationStateIgnored @QueuedPresentation var sheet: SequenceSheetFeature.State?
	}

	enum Action {
		case downloads(OwnedDownloadsFeature.Action)
		case connectionToggled, urgentUpdate, showHistory
		case header(QueuedPresentationAction<Never>)
		case historyTitle(QueuedPresentationAction<Never>)
		case example(LibraryExample)
		case requestSheet(after: SheetPredecessor)
		case toast(QueuedPresentationAction<Never>)
		case sheet(QueuedPresentationAction<SequenceSheetFeature.Action>)
	}

	static var presentations: LibraryPresentations<Self> {
		.init(
			.scope(state: \.downloads, action: \.downloads) { OwnedDownloadsFeature() },
			.inline(\.$header, action: \.header, intent: { _, notice in notice }),
			.overlayAlert(\.$historyTitle, action: \.historyTitle, intent: .activityHistory),
			.toast(\.$toast, action: \.toast, intent: { _, toast in .exampleToast(toast) }),
			.sheet(\.$sheet, action: \.sheet, intent: { _, sheet in .exampleSheet(after: sheet.after) }) {
				SequenceSheetFeature()
			}
		)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .connectionToggled:
				state.isOnline.toggle()
				if !state.isOnline {
					state.$header.append(.offline)
				} else if let offline = state.$header.entries.first(where: { $0.request == .offline }) {
					state.$header.remove(offline.id)
				}
			case .urgentUpdate:
				state.$header.append(.urgentUpdate)
			case .showHistory:
				// The title is fixed. The card reads live activity even if it waited behind a toast.
				state.$historyTitle.request(WorkspaceNotice.activityHistory.title)
			case .example(.threeAtOnce):
				for toast in LibraryToast.simultaneous { state.$toast.append(toast) }
			case .example(.threeInOrder):
				for toast in LibraryToast.sequential { state.$toast.append(toast) }
			case let .example(.thenSheet(first)):
				switch first {
				case .toast: state.$toast.append(.beforeSheet)
				case .history: state.$historyTitle.request(WorkspaceNotice.activityHistory.title)
				}
				// Submit in order on two reducer turns. Both requests exist before either view appears.
				return .send(.requestSheet(after: first))
			case let .requestSheet(first):
				state.$sheet.append(.init(after: first))
			case .downloads, .header, .historyTitle, .toast, .sheet:
				break
			}
			return .none
		}
	}
}

@Reducer
struct SequenceSheetFeature {
	@ObservableState struct State: Equatable { let after: SheetPredecessor }
	enum Action { case done }
	@Dependency(\.dismiss) var dismiss

	var body: some ReducerOf<Self> {
		Reduce { _, _ in .run { [dismiss] _ in await dismiss() } }
	}
}

@Reducer
struct OwnedDownloadsFeature: QueuedPresentationProviding {
	@ObservableState struct State: Equatable {
		var rows: IdentifiedArrayOf<OwnedDownloadRow.State> = [
			.init(id: "Field notes.pdf"), .init(id: "Trail map.pdf")
		]
		var history: [DownloadActivity] = []
	}

	enum Action {
		case rows(IdentifiedActionOf<OwnedDownloadRow>)
		case visitEnded
	}
	@Dependency(\.uuid) var uuid

	static var presentations: LibraryPresentations<Self> {
		.forEach(\.rows, action: \.rows) { OwnedDownloadRow() }
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .rows(.element(_, .activity(message))):
				state.history.append(DownloadActivity(id: uuid(), message: message))
			case .visitEnded:
				return .merge(state.rows.map { .cancel(id: $0.delayID) })
			case .rows:
				break
			}
			return .none
		}
	}
}

@Reducer
struct OwnedDownloadRow: QueuedPresentationProviding {
	@ObservableState struct State: Equatable, Identifiable {
		let id: String
		let delayID = UUID()
		var retries = 0
		var checks = 0
		@ObservationStateIgnored @QueuedPresentation var message: Int?
		@ObservationStateIgnored @QueuedPresentation var failure: String?
	}

	enum FailureAction: Equatable { case retryTapped }
	enum Action: Equatable {
		case checkFile, failed, delayedFailure
		case message(QueuedPresentationAction<Never>)
		case failure(QueuedPresentationAction<FailureAction>)
		case activity(String)
	}
	@Dependency(\.continuousClock) var clock

	static var presentations: LibraryPresentations<Self> {
		.init(
			.inline(\.$message, action: \.message, intent: { state, number in .fileChecked(file: state.id, number: number) }),
			.toast(\.$failure, action: \.failure, intent: { state, _ in .downloadFailed(file: state.id) })
		)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .checkFile:
				state.checks += 1
				state.$message.append(state.checks)
			case .failed:
				let title = WorkspaceNotice.downloadFailed(file: state.id).title
				state.$failure.append(title)
				return .send(.activity(title))
			case .delayedFailure:
				return .run { [clock] send in
					try await clock.sleep(for: .seconds(3))
					await send(.failed)
				}
				.cancellable(id: state.delayID)
			case let .failure(.presented(id, .retryTapped)):
				state.retries += 1
				state.$failure.remove(id)
				return .send(.activity("Retried \(state.id)"))
			case .message, .failure, .activity:
				break
			}
			return .none
		}
	}
}
