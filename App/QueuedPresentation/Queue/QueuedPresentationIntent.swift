import Foundation

protocol QueuedPresentationIntent: Equatable, Sendable {
	associatedtype Response: Equatable & Sendable = Never

	var title: String { get }
	var kind: QueuedPresentationKind { get }
	var priority: QueuedPresentationPriority { get }
	var timing: PresentationTiming { get }
	var coalesces: Bool { get }
	var interruptsVisibleToasts: Bool { get }
	var expiresWhilePending: Bool { get }
	func supersedes(_ other: Self) -> Bool
	func accepts(_ response: Response) -> Bool
}

struct PresentationTiming: Equatable, Sendable {
	static let toastDuration: Duration = .seconds(4)
	var duration: Duration?
	var cooldown: Duration = .zero
}

extension QueuedPresentationIntent {
	var timing: PresentationTiming {
		if case .toast = kind { return PresentationTiming(duration: PresentationTiming.toastDuration) }
		return PresentationTiming()
	}
	var priority: QueuedPresentationPriority { .normal }
	var coalesces: Bool { true }
	var interruptsVisibleToasts: Bool { false }
	var expiresWhilePending: Bool { true }
	func supersedes(_ other: Self) -> Bool { false }
	func accepts(_ response: Response) -> Bool { false }
}

enum QueuedPresentationPriority: Sendable { case normal, high }

enum ToastPlacement: String, CaseIterable, Hashable, Sendable { case top, center, bottom }

enum QueuedPresentationKind: Hashable, Sendable {
	case sheet, alert, overlayAlert, toast(ToastPlacement), inline(String)

	var label: String {
		switch self {
		case .sheet: "sheet"
		case .alert: "alert"
		case .overlayAlert: "overlay alert"
		case let .inline(slot): "inline · \(slot)"
		case let .toast(edge): "\(edge.rawValue) toast"
		}
	}
}

enum PresentationCommand<Intent: QueuedPresentationIntent>: Equatable, Sendable {
	case submit([Intent], source: PresentationSource)
	case withdraw(Intent)

	static func request(_ intent: Intent, fileID: String = #fileID, line: UInt = #line) -> Self {
		submit([intent], fileID: fileID, line: line)
	}

	static func submit(_ intents: [Intent], fileID: String = #fileID, line: UInt = #line) -> Self {
		.submit(intents, source: PresentationSource(fileID: fileID, line: line))
	}
}

extension PresentationQueueFeature.Request {
	init(id: UUID, intent: Intent, source: PresentationSource) {
		self.init(id: id, intent: intent, kind: intent.kind, priority: intent.priority,
				  interruptsVisibleToasts: intent.interruptsVisibleToasts, source: source)
	}
}
