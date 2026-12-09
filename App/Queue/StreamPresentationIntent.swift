import Foundation

/// Child reducers describe the event or destination. Only the queue assigns presentation policy.
enum StreamPresentationIntent: Equatable, Sendable {
	case playerDetails
	case playerNeedsAttention
	case reconnectChat
	case reviewUnreadMessages
	case chatSynced
	case messagePinned
	case activity(String)
	case edit(EditorOwner)

	var coalesces: Bool {
		if case .activity = self { return false }
		return true
	}

	var title: String {
		switch self {
		case .playerDetails, .playerNeedsAttention: "Player details"
		case .reconnectChat: "Reconnect chat?"
		case .reviewUnreadMessages: "Unread messages"
		case .chatSynced: "Chat is up to date"
		case .messagePinned: "Message pinned to channel"
		case let .activity(message): message
		case let .edit(owner): owner.name
		}
	}
}

enum PresentationCommand: Equatable, Sendable {
	case submit([StreamPresentationIntent], source: PresentationSource)
	case withdraw(StreamPresentationIntent)
	case dismiss(UUID)

	static func request(_ intent: StreamPresentationIntent, fileID: String = #fileID, line: UInt = #line) -> Self {
		submit([intent], fileID: fileID, line: line)
	}

	static func submit(_ intents: [StreamPresentationIntent], fileID: String = #fileID, line: UInt = #line) -> Self {
		.submit(intents, source: PresentationSource(fileID: fileID, line: line))
	}
}

extension PresentationQueueFeature.Request {
	init(id: UUID, intent: StreamPresentationIntent, source: PresentationSource) {
		let policy: (kind: PresentationQueueFeature.Kind, priority: PresentationQueueFeature.Priority) = switch intent {
		case .playerDetails, .edit: (.sheet, .normal)
		case .playerNeedsAttention: (.sheet, .high)
		case .reconnectChat: (.alert, .high)
		case .reviewUnreadMessages: (.overlayAlert, .normal)
		case .chatSynced: (.toast(.top), .normal)
		case .messagePinned, .activity: (.toast(.bottom), .normal)
		}
		self.init(id: id, intent: intent, kind: policy.kind, priority: policy.priority,
				  interruptsVisibleToasts: intent == .playerNeedsAttention, source: source)
	}
}

/// The app composes typed button actions. The queue validates the grant before delivering one.
enum StreamAlertResponse: Equatable, Sendable {
	case chat(ChatFeature.AlertAction)
	case unreadPrompt(ChatFeature.UnreadAction)

	func belongs(to intent: StreamPresentationIntent) -> Bool {
		switch (self, intent) {
		case (.chat(.retry), .reconnectChat), (.unreadPrompt(.markAllRead), .reviewUnreadMessages): true
		default: false
		}
	}
}
