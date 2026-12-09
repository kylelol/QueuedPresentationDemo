import ComposableArchitecture
import Foundation

/// An identified destination observed by the scheduling bridge. Domain state stays with its owner.
struct OwnedPresentation: Identifiable, Equatable {
	let id: UUID
	let intent: StreamPresentationIntent
	let source: PresentationSource

	init(id: UUID, intent: StreamPresentationIntent, fileID: String = #fileID, line: UInt = #line) {
		self.id = id
		self.intent = intent
		self.source = PresentationSource(fileID: fileID, line: line)
	}
}

@ObservableState
struct QueuedNotice: Identifiable, Equatable, Sendable {
	let id: UUID
	let message: String

	init(_ message: String) {
		@Dependency(\.uuid) var uuid
		id = uuid()
		self.message = message
	}
}
