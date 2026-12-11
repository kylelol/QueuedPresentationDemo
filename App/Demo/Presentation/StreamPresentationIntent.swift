import ComposableArchitecture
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
	case exampleToast(ChannelFeature.ExampleToast)
	case edit(EditorOwner)

	var coalesces: Bool {
		switch self {
		case .activity, .exampleToast: false
		default: true
		}
	}

	var title: String {
		switch self {
		case .playerDetails, .playerNeedsAttention: "Player details"
		case .reconnectChat: "Reconnect chat?"
		case .reviewUnreadMessages: "Unread messages"
		case .chatSynced: "Chat is up to date"
		case .messagePinned: "Message pinned to channel"
		case let .activity(message): message
		case let .exampleToast(toast): toast.title
		case let .edit(owner): owner.name
		}
	}
}

typealias StreamQueuedReducer<Feature: Reducer> = QueuedReducer<Feature.State, Feature.Action, StreamPresentationIntent>

typealias StreamPresentationQueue = PresentationQueueFeature<StreamPresentationIntent>

extension StreamPresentationIntent: QueuedPresentationIntent {
	var kind: QueuedPresentationKind {
		switch self {
		case .playerDetails, .playerNeedsAttention, .edit: .sheet
		case .reconnectChat: .alert
		case .reviewUnreadMessages: .overlayAlert
		case .chatSynced: .toast(.top)
		case let .exampleToast(toast): .toast(toast.placement)
		case .messagePinned, .activity: .toast(.bottom)
		}
	}

	var priority: QueuedPresentationPriority {
		switch self {
		case .playerNeedsAttention, .reconnectChat: .high
		default: .normal
		}
	}

	var interruptsVisibleToasts: Bool { self == .playerNeedsAttention }

	func supersedes(_ other: Self) -> Bool {
		self == .playerNeedsAttention && other == .playerDetails
	}

	func accepts(_ response: StreamAlertResponse) -> Bool {
		switch (self, response) {
		case (.reconnectChat, .chat(.retry)), (.reviewUnreadMessages, .unreadPrompt(.markAllRead)): true
		default: false
		}
	}
}

/// The app composes typed button actions. The queue validates the grant before delivering one.
@CasePathable
enum StreamAlertResponse: Equatable, Sendable {
	case chat(ChatFeature.AlertAction)
	case unreadPrompt(ChatFeature.UnreadAction)
}
