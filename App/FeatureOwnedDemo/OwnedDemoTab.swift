import ComposableArchitecture
import SwiftUI

struct OwnedDemoTab: View {
	let isSelected: Bool
	@State private var personal = Store(initialState: OwnedScreenFeature.State(name: "Personal library")) { OwnedScreenFeature() }
	@State private var shared = Store(initialState: OwnedScreenFeature.State(name: "Shared library")) { OwnedScreenFeature() }

	var body: some View {
		LibraryWorkspaces(
			title: "Feature-owned", isSelected: isSelected, personal: personal, shared: shared,
			enter: .enter, leave: .leave
		) { screen in
			OwnedLibraryPage(screen: screen)
		}
	}
}

struct OwnedLibraryPage: View {
	let screen: StoreOf<OwnedScreenFeature>

	var body: some View {
		LibraryPage(waiting: screen.queue.pending) {
			OwnedLibraryView(name: screen.name, store: screen.scope(state: \.workspace.library, action: \.workspace.library))
		}
		.queuedPresentationHost(
			screen.scope(state: \.queue, action: \.queue),
			isSelected: screen.queue.visibility != .offscreen
		)
	}
}

private struct OwnedLibraryView: View {
	let name: String
	@Bindable var store: StoreOf<OwnedLibraryFeature>

	var body: some View {
		ExampleSection(name) {
			LibraryActions(
				isOnline: store.isOnline,
				toggleConnection: { store.send(.connectionToggled) },
				requestUpdate: { store.send(.urgentUpdate) },
				showHistory: { store.send(.showHistory) }
			)
			.queuedInline(item: $store.scope(\.$header, action: \.header)) { controls, item in
				if let item { LibraryBanner(notice: item.value, dismiss: item.dismiss) }
				controls
			}
			.overlayAlert(item: $store.scope(\.$historyTitle, action: \.historyTitle)) { title, dismiss in
				ActivityHistoryCard(title: title, history: store.downloads.history, dismiss: dismiss)
			}
		}
		ExampleSection("Downloads") {
			ForEach(store.scope(state: \.downloads.rows, action: \.downloads.rows)) { row in
				if row.state.id != store.downloads.rows.first?.id { Divider() }
				OwnedDownloadView(store: row)
			}
			DownloadHint()
		}
		LibraryExamples { store.send(.example($0)) }
			.toast(item: $store.scope(\.$toast, action: \.toast)) { toast, dismiss in
				ActivityToast(message: toast.title, dismiss: dismiss)
			}
			.sheet(item: $store.scope(\.$sheet, action: \.sheet)) { sheet in
				SequenceSheet(after: sheet.after, done: { sheet.send(.done) })
			}
	}
}

private struct OwnedDownloadView: View {
	@Bindable var store: StoreOf<OwnedDownloadRow>

	var body: some View {
		let file = store.state.id
		DownloadControls(
			file: file, retries: store.retries,
			check: { store.send(.checkFile) },
			fail: { store.send(.failed) },
			failLater: { store.send(.delayedFailure) }
		)
		.queuedInline(item: $store.scope(\.$message, action: \.message)) { controls, item in
			controls
			if let item { FileCheckResult(file: file, number: item.value, dismiss: item.dismiss) }
		}
		.toast(item: $store.scope(\.$failure, action: \.failure)) { title, send, dismiss in
			DownloadFailureToast(title: title, retry: { send(.retryTapped) }, dismiss: dismiss)
		}
	}
}
