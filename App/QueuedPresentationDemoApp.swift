import ComposableArchitecture
import SwiftUI

@main
struct QueuedPresentationDemoApp: App {
	var body: some Scene {
		WindowGroup {
			// Mounted presentation tests supply their own room, window and clock.
			if isTesting { Color.clear } else { Rooms() }
		}
	}

	private struct Rooms: View {
		@State private var store = Store(initialState: StreamPagesFeature.State()) { StreamPagesFeature() }

		var body: some View { StreamPagesScreen(store: store) }
	}
}
