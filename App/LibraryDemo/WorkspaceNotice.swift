import Foundation

/// Both implementations use identical scheduling rules and queue labels.
enum WorkspaceNotice: QueuedPresentationIntent {
	case downloadFailed(file: String)
	case fileChecked(file: String, number: Int)
	case offline, urgentUpdate, activityHistory, downloadTip
	case exampleToast(LibraryToast)
	case exampleSheet(after: SheetPredecessor)

	static let tip = "downloadTip"
	static let header = "workspaceHeader"
	static func row(_ file: String) -> String { "download.\(file)" }

	var title: String {
		switch self {
		case let .downloadFailed(file): "\(file) failed"
		case let .fileChecked(file, number): "\(file) · Check \(number) complete"
		case .offline: "Working offline"
		case .downloadTip: "Download tip"
		case .urgentUpdate: "Library update available"
		case .activityHistory: "Activity history"
		case let .exampleToast(toast): toast.title
		case .exampleSheet: "Sequence complete"
		}
	}

	var kind: QueuedPresentationKind {
		switch self {
		case .downloadFailed: .toast(.bottom)
		case let .fileChecked(file, _): .inline(Self.row(file))
		case .offline, .urgentUpdate: .inline(Self.header)
		case .downloadTip: .inline(Self.tip)
		case .activityHistory: .overlayAlert
		case let .exampleToast(toast): .toast(toast.placement)
		case .exampleSheet: .sheet
		}
	}

	enum Response: Equatable, Sendable {
		case closeTapped, swiped, retryTapped, doneTapped, acknowledged
	}

	func accepts(_ response: Response) -> Bool {
		switch (self, response) {
		case (.downloadFailed, .retryTapped), (.downloadFailed, .closeTapped), (.downloadFailed, .swiped),
			 (.exampleToast, .closeTapped), (.exampleToast, .swiped), (.urgentUpdate, .acknowledged),
			 (.activityHistory, .closeTapped), (.exampleSheet, .doneTapped), (.exampleSheet, .swiped),
			 (.fileChecked, .doneTapped), (.downloadTip, .doneTapped):
			return true
		default: return false
		}
	}

	var timing: PresentationTiming {
		switch self {
		case .downloadTip: .init(duration: .seconds(5), cooldown: .seconds(1))
		case .downloadFailed, .exampleToast: .init(duration: PresentationTiming.toastDuration)
		default: .init()
		}
	}

	// One-way requests can collapse into an existing banner or history card.
	// Each toast, check or sheet should get its own turn, even when the content is identical.
	var coalesces: Bool { self == .activityHistory || self == .offline }
	var priority: QueuedPresentationPriority { self == .urgentUpdate ? .high : .normal }
	var expiresWhilePending: Bool { self != .offline }
}

enum LibraryExample: Equatable, Sendable {
	case threeAtOnce, threeInOrder
	case thenSheet(SheetPredecessor)
}

enum SheetPredecessor: Equatable, Sendable {
	case toast, history
}

struct LibraryToast: Equatable, Sendable {
	let title: String
	let placement: ToastPlacement

	static let simultaneous = [ToastPlacement.top, .center, .bottom].enumerated().map { index, placement in
		Self(title: "Toast \(index + 1) · \(placement.rawValue.capitalized)", placement: placement)
	}
	static let sequential = (1...3).map { Self(title: "Toast \($0) of 3", placement: .bottom) }
	static let beforeSheet = Self(title: "Next up · Sheet", placement: .bottom)
}

struct DownloadActivity: Equatable, Identifiable {
	let id: UUID
	let message: String
}
