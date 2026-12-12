import ComposableArchitecture
import SwiftUI

struct NoticeDemoTab: View {
	let isSelected: Bool
	@State private var personal = Store(initialState: NoticeScreenFeature.State(name: "Personal library")) { NoticeScreenFeature() }
	@State private var shared = Store(initialState: NoticeScreenFeature.State(name: "Shared library")) { NoticeScreenFeature() }
	@State private var showsShared = false

	var body: some View {
		let screen = showsShared ? shared : personal
		NavigationStack {
			VStack(spacing: 0) {
				Picker("Workspace", selection: $showsShared) {
					Text("Personal").tag(false)
					Text("Shared").tag(true)
				}
				.pickerStyle(.segmented)
				.padding(.horizontal)
				.padding(.vertical, 8)

				List {
					Section {
						WorkspaceHeader(name: screen.name, store: screen.scope(state: \.workspace.library, action: \.workspace.library))
					}
					WorkspaceControls(store: screen.scope(state: \.workspace, action: \.workspace))
					Section("Queue") {
						LabeledContent("Waiting", value: "\(screen.queue.pending.count)")
						ForEach(screen.queue.pending) { request in
							Text(request.intent.title).font(.subheadline)
						}
					}
				}
				.modifier(NoticeSlots(store: screen))
				.id(screen.queue.queueID)
			}
			.navigationTitle("Notice center")
			.navigationBarTitleDisplayMode(.inline)
		}
		.onChange(of: isSelected && !showsShared, initial: true) { _, visible in
			personal.send(visible ? .enter : .leave)
		}
		.onChange(of: isSelected && showsShared, initial: true) { _, visible in
			shared.send(visible ? .enter : .leave)
		}
		.onDisappear {
			personal.send(.leave)
			shared.send(.leave)
		}
		.onAppear {
			if isSelected { screen.send(.enter) }
		}
	}
}

private struct WorkspaceControls: View {
	let store: StoreOf<NoticeWorkspaceFeature>
	var body: some View {
		LibraryControls(store: store.scope(state: \.library, action: \.library))
	}
}

private struct LibraryControls: View {
	let store: StoreOf<NoticeLibraryFeature>

	var body: some View {
		Section("Library notices") {
			Button(store.isOnline ? "Go offline" : "Reconnect", systemImage: "wifi") {
				store.send(.connectionToggled)
			}
			Button("Request urgent update", systemImage: "bell.badge") { store.send(.urgentUpdate) }
			Button("Show activity history", systemImage: "clock.arrow.circlepath") { store.send(.showHistory) }
		}
		DownloadRows(store: store.scope(state: \.downloads, action: \.downloads))
	}
}

private struct DownloadRows: View {
	let store: StoreOf<NoticeDownloadsFeature>

	var body: some View {
		Section {
			ForEach(store.scope(state: \.rows, action: \.rows)) { row in
				DownloadRow(store: row)
			}
		} header: {
			Text("Downloads")
		} footer: {
			Text("Tap Check file twice, then Done to see the next message. Each file has its own inline slot. Both files share the bottom toast.")
		}
	}
}

private struct DownloadRow: View {
	let store: StoreOf<NoticeDownloadRow>

	var body: some View {
		let file = store.state.id
		VStack(alignment: .leading, spacing: 8) {
			HStack {
				Text(file).font(.headline)
				Spacer()
				Text("Retries: \(store.retries)").font(.caption).foregroundStyle(.secondary)
			}
			HStack {
				Button("Check file") { store.send(.checkFile) }
					.accessibilityLabel("Check \(file)")
				Button("Fail download") { store.send(.failed) }
					.accessibilityLabel("Fail \(file)")
				Button("Fail in 3s") { store.send(.delayedFailure) }
					.accessibilityLabel("Fail \(file) in 3 seconds")
			}
			.queuedInline(slot: WorkspaceNotice.row(file), value: store.message) { controls, item in
				controls
				if let item, case let .fileChecked(_, number) = item.value {
					HStack {
						Label("Check \(number) complete", systemImage: "checkmark.circle.fill")
							.font(.subheadline)
						Spacer()
						Button("Done", action: item.dismiss).accessibilityLabel("Done with check \(number) for \(file)")
					}
				}
			}
			.buttonStyle(.bordered)
			.controlSize(.small)
		}
		.padding(.vertical, 4)
	}
}
