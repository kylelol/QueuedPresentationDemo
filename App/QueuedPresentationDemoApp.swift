import ComposableArchitecture
import SwiftUI

@main
struct QueuedPresentationDemoApp: App {
	var body: some Scene {
		WindowGroup {
			// Mounted presentation tests supply their own room, window and clock.
			if isTesting { Color.clear } else { DemoTabs() }
		}
	}

	private struct DemoTabs: View {
		enum Demo { case featureOwned, notices, queueLab }
		@State private var selected: Demo = .featureOwned
		@State private var store = Store(initialState: StreamPagesFeature.State()) { StreamPagesFeature() }

		var body: some View {
			TabView(selection: $selected) {
				Tab("Feature-owned", systemImage: "rectangle.stack", value: Demo.featureOwned) {
					OwnedDemoTab(isSelected: selected == .featureOwned)
				}
				Tab("Notice center", systemImage: "tray.full", value: Demo.notices) {
					NoticeDemoTab(isSelected: selected == .notices)
				}
				Tab("Queue lab", systemImage: "flask", value: Demo.queueLab) {
					StreamPagesScreen(store: store)
				}
			}
			.onChange(of: selected, initial: true) { _, tab in
				store.send(tab == .queueLab ? .appeared : .tabHidden)
			}
		}
	}
}
