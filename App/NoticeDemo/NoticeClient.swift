import ComposableArchitecture
import Foundation

/// Semantic inputs shared by senders and the screen's standardized components.
enum WorkspaceNotice: QueuedPresentationIntent {
	case downloadFailed(file: String)
	case fileChecked(file: String, number: Int)
	case offline, urgentUpdate, activityHistory

	static let header = "workspaceHeader"
	static func row(_ file: String) -> String { "download.\(file)" }

	var title: String {
		switch self {
		case let .downloadFailed(file): "\(file) failed"
		case let .fileChecked(file, number): "\(file) · Check \(number) complete"
		case .offline: "Working offline"
		case .urgentUpdate: "Library update available"
		case .activityHistory: "Activity history"
		}
	}

	var kind: QueuedPresentationKind {
		switch self {
		case .downloadFailed: .toast(.bottom)
		case let .fileChecked(file, _): .inline(Self.row(file))
		case .offline, .urgentUpdate: .inline(Self.header)
		case .activityHistory: .overlayAlert
		}
	}

	var priority: QueuedPresentationPriority { self == .urgentUpdate ? .high : .normal }
	var expiresWhilePending: Bool { self != .offline }
}

enum NoticeOutcome: Equatable, Sendable {
	case retryTapped
	case ended(QueuedPresentationLifecycle.EndReason)
}

struct NoticeClient: Sendable {
	// A reader stays attached to this workspace, even as request clients change between visits.
	var message: @Sendable (_ slot: String) -> SharedReader<WorkspaceNotice?> = { _ in .init(value: nil) }
	var submit: @Sendable (WorkspaceNotice, PresentationSource) -> Void
	var awaitResponse: @Sendable (WorkspaceNotice, PresentationSource) async -> NoticeOutcome
	var clearOffline: @Sendable () -> Void

	func reading(_ grants: SharedReader<[String: PresentationQueueFeature<WorkspaceNotice>.InlineGrant]>) -> Self {
		var client = self
		client.message = { slot in grants.read { $0[slot]?.request.intent } }
		return client
	}

	func post(_ notice: WorkspaceNotice, fileID: String = #fileID, line: UInt = #line) {
		submit(notice, .init(fileID: fileID, line: line))
	}

	func request(_ notice: WorkspaceNotice, fileID: String = #fileID, line: UInt = #line) async -> NoticeOutcome {
		await awaitResponse(notice, .init(fileID: fileID, line: line))
	}
}

extension NoticeClient: DependencyKey {
	// An unselected workspace discards presentation work.
	static let liveValue = Self(submit: { _, _ in }, awaitResponse: { _, _ in .ended(.offscreen) }, clearOffline: {})
}

extension DependencyValues {
	var notices: NoticeClient {
		get { self[NoticeClient.self] }
		set { self[NoticeClient.self] = newValue }
	}
}
