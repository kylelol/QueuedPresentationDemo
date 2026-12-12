import ComposableArchitecture
import SwiftUI

/// Only navigation is shared. Each tab supplies two independent stores and its own screen.
struct LibraryWorkspaces<State: ObservableState, Action, Page: View>: View {
	let title: String
	let isSelected: Bool
	let personal: Store<State, Action>
	let shared: Store<State, Action>
	let enter: Action
	let leave: Action
	@ViewBuilder let page: (Store<State, Action>) -> Page
	@State private var showsShared = false

	var body: some View {
		NavigationStack {
			VStack(spacing: 0) {
				Picker("Workspace", selection: $showsShared) {
					Text("Personal").tag(false)
					Text("Shared").tag(true)
				}
				.pickerStyle(.segmented)
				.padding(.horizontal)
				.padding(.vertical, 8)

				page(showsShared ? shared : personal)
					.id(showsShared)
			}
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
		}
		.onChange(of: isSelected && !showsShared, initial: true) { _, visible in
			personal.send(visible ? enter : leave)
		}
		.onChange(of: isSelected && showsShared, initial: true) { _, visible in
			shared.send(visible ? enter : leave)
		}
		.onDisappear {
			personal.send(leave)
			shared.send(leave)
		}
		.onAppear {
			if isSelected { (showsShared ? shared : personal).send(enter) }
		}
	}
}

struct LibraryPage<Content: View>: View {
	let waiting: [PresentationQueueFeature<WorkspaceNotice>.Request]
	@ViewBuilder let content: () -> Content

	var body: some View {
		// Keep both rows mounted while scrolling. A feature-owned toast has its presenter on the row.
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				content()
				Text("Tap Check file twice, then Done to see the next message. Each file has its own inline slot. Both files share the bottom toast.")
					.font(.footnote)
					.foregroundStyle(.secondary)
				ExampleSection("Queue") {
					LabeledContent("Waiting", value: "\(waiting.count)")
					ForEach(waiting) { request in
						Text(request.intent.title).font(.subheadline)
					}
				}
			}
			.padding(16)
			.frame(maxWidth: 650)
			.frame(maxWidth: .infinity)
		}
		.background(Color(.systemGroupedBackground))
	}
}
