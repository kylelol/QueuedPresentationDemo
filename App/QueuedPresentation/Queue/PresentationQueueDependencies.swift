import ComposableArchitecture
import Foundation
import OSLog

struct QueueAnalytics<Intent: QueuedPresentationIntent>: DependencyKey, Sendable {
	var record: @Sendable (PresentationQueueFeature<Intent>.Event) -> Void

	static var liveValue: Self {
		let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "QueuedPresentation", category: "Queue")
		return Self { event in
			logger.info("\(event.summary, privacy: .public) · \(event.diagnostics, privacy: .public)")
		}
	}
	static var testValue: Self { Self { _ in } }
}

// A shared monotonic timebase lets admission compare deadlines and effects sleep until the same instant.
private enum PresentationClockKey: DependencyKey {
	static let liveValue = AnyClock(ContinuousClock())
}

extension DependencyValues {
	var presentationClock: AnyClock<Duration> {
		get { self[PresentationClockKey.self] }
		set { self[PresentationClockKey.self] = newValue }
	}
}
