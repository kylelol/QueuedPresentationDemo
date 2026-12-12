import ComposableArchitecture
import SwiftUI

struct NoticeDemoTab: View {
	let isSelected: Bool
	@State private var personal = Store(initialState: NoticeScreenFeature.State(name: "Personal library")) { NoticeScreenFeature() }
	@State private var shared = Store(initialState: NoticeScreenFeature.State(name: "Shared library")) { NoticeScreenFeature() }

	var body: some View {
		LibraryWorkspaces(
			title: "Notice center", isSelected: isSelected, personal: personal, shared: shared,
			enter: .enter, leave: .leave
		) { screen in
			NoticeLibraryPage(screen: screen)
		}
	}
}

struct NoticeLibraryPage: View {
	let screen: StoreOf<NoticeScreenFeature>

	var body: some View {
		LibraryPage(waiting: screen.queue.pending) {
			NoticeLibraryView(name: screen.name, store: screen.scope(state: \.workspace.library, action: \.workspace.library))
		}
		.modifier(NoticeSlots(store: screen))
	}
}

private struct NoticeLibraryView: View {
	let name: String
	let store: StoreOf<NoticeLibraryFeature>

	var body: some View {
		ExampleSection(name) {
			LibraryActions(
				isOnline: store.isOnline,
				toggleConnection: { store.send(.connectionToggled) },
				requestUpdate: { store.send(.urgentUpdate) },
				showHistory: { store.send(.showHistory) }
			)
			.queuedInline(slot: WorkspaceNotice.header, value: store.header) { controls, item in
				if let item { LibraryBanner(notice: item.value, dismiss: item.dismiss) }
				controls
			}
		}
		ExampleSection("Downloads") {
			ForEach(store.scope(state: \.downloads.rows, action: \.downloads.rows)) { row in
				if row.state.id != store.downloads.rows.first?.id { Divider() }
				NoticeDownloadView(store: row)
			}
			DownloadHint()
		}
		LibraryExamples { store.send(.example($0)) }
	}
}

private struct NoticeDownloadView: View {
	let store: StoreOf<NoticeDownloadRow>

	var body: some View {
		let file = store.state.id
		DownloadControls(
			file: file, retries: store.retries,
			check: { store.send(.checkFile) },
			fail: { store.send(.failed) },
			failLater: { store.send(.delayedFailure) }
		)
		.queuedInline(slot: WorkspaceNotice.row(file), value: store.message) { controls, item in
			controls
			if let item, case let .fileChecked(_, number) = item.value {
				FileCheckResult(file: file, number: number, dismiss: item.dismiss)
			}
		}
	}
}
