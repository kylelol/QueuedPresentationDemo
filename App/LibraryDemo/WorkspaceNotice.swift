import Foundation

/// Both implementations use identical scheduling rules and queue labels.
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

struct DownloadActivity: Equatable, Identifiable {
	let id: UUID
	let message: String
}
