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
					Section { WorkspaceHeader(store: screen) }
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
				VStack(alignment: .leading, spacing: 8) {
					HStack {
						Text(row.state.id).font(.headline)
						Spacer()
						Text("Retries: \(row.retries)").font(.caption).foregroundStyle(.secondary)
					}
					HStack {
						Button("Fail download") { row.send(.failed) }
							.accessibilityLabel("Fail \(row.state.id)")
						Button("Fail in 3s") { row.send(.delayedFailure) }
							.accessibilityLabel("Fail \(row.state.id) in 3 seconds")
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
				}
				.padding(.vertical, 4)
			}
		} header: {
			Text("Downloads")
		} footer: {
			Text("Screen → Workspace → Library → Downloads → Row. Retry is handled by the row that requested the toast.")
		}
	}
}
