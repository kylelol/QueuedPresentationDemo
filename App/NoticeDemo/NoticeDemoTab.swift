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
		if let visitID = screen.visitID {
			let workspace = screen.scope(state: \.workspace, action: \.workspace)
			LibraryPage(waiting: screen.queue.pending) {
				NoticeLibraryView(name: screen.name, store: workspace.scope(state: \.library, action: \.library))
			}
			.modifier(NoticeSlots(store: workspace, history: screen.history))
			.id(visitID)
		}
	}
}

private struct NoticeLibraryView: View {
	let name: String
	let store: StoreOf<NoticeLibraryFeature>

	var body: some View {
		ExampleSection(name) {
			if let item = store.presented(\.$header) {
				LibraryBanner(notice: item.value) { item.send(.acknowledged) }
					.onAppear { item.appeared() }
					.id(item.id)
			}
			LibraryActions(
				isOnline: store.isOnline,
				toggleConnection: { store.send(.connectionToggled) },
				requestUpdate: { store.send(.urgentUpdate) },
				showHistory: { store.send(.showHistory) }
			)
		}
		.noticeSlot(store, \.$header)
		NoticeDownloadsView(store: store.scope(state: \.downloads, action: \.downloads))
		LibraryExamples { store.send(.example($0)) }
	}
}

private struct NoticeDownloadsView: View {
	let store: StoreOf<NoticeDownloadsFeature>

	var body: some View {
		ExampleSection("Downloads") {
			ForEach(store.scope(state: \.rows, action: \.rows)) { row in
				if row.state.id != store.rows.first?.id { Divider() }
				NoticeDownloadView(store: row)
			}
			Divider()
			Button("Queue download tip", systemImage: "lightbulb") { store.send(.queueTip) }
			if let tip = store.presented(\.$tip) {
				DownloadTip { tip.send(.doneTapped) }
					.onAppear { tip.appeared() }
					.id(tip.id)
			} else {
				DownloadHint()
			}
			if case let .ended(reason) = store.lastTipOutcome {
				LabeledContent("Last tip", value: reason == .timedOut ? "Timed out" : reason == .dismissed ? "Done tapped" : "Ended")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.noticeSlot(store, \.$tip)
	}
}

private struct DownloadTip: View {
	let done: () -> Void

	var body: some View {
		HStack {
			Text("Try Fail download, then Retry on the toast. This tip clears after 5 seconds. Queue another to see the 1-second gap.")
				.font(.footnote)
			Spacer()
			Button("Done", action: done)
				.buttonStyle(.bordered)
				.accessibilityLabel("Done with download tip")
		}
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
		.noticeSlot(store, \.$message)
		if let item = store.presented(\.$message), case let .fileChecked(_, number) = item.value {
			FileCheckResult(file: file, number: number) { item.send(.doneTapped) }
				.onAppear { item.appeared() }
				.id(item.id)
		}
	}
}
