import ComposableArchitecture
import Foundation

typealias NoticeQueue = PresentationQueueFeature<WorkspaceNotice>

enum NoticeOutcome: Equatable, Sendable {
	case retryTapped
	case ended(QueuedPresentationLifecycle.EndReason)
	case listenerCancelled
}

struct NoticeGrant: Equatable, Sendable {
	let turn: NoticeQueue.Turn
	let value: WorkspaceNotice
}

typealias NoticeGrants = [QueuedPresentationKind: NoticeGrant]

@propertyWrapper
struct NoticeSlot: Equatable, Sendable {
	let kind: QueuedPresentationKind
	private let reader: SharedReader<NoticeGrant?>

	init(_ kind: QueuedPresentationKind) {
		@Dependency(\.notices) var notices
		self.kind = kind
		self.reader = notices.reader(kind)
	}

	var wrappedValue: WorkspaceNotice? { grant?.value }
	var projectedValue: Self { self }
	var grant: NoticeGrant? { reader.wrappedValue }
}

struct NoticeClient: Sendable {
	var reader: @Sendable (QueuedPresentationKind) -> SharedReader<NoticeGrant?> = { _ in .init(value: nil) }
	var submit: @Sendable (WorkspaceNotice, PresentationSource) -> Void
	var awaitResponse: @Sendable (WorkspaceNotice, PresentationSource) async -> NoticeOutcome
	var report: @Sendable (NoticeQueue.SlotEvent) -> Void
	var connectionChanged: @Sendable (Bool) -> Void

	func reading(_ grants: SharedReader<NoticeGrants>) -> Self {
		var client = self
		client.reader = { kind in grants.read { $0[kind] } }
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
	static let liveValue = Self(
		submit: { _, _ in }, awaitResponse: { _, _ in .ended(.offscreen) },
		report: { _ in }, connectionChanged: { _ in }
	)
}

extension DependencyValues {
	var notices: NoticeClient {
		get { self[NoticeClient.self] }
		set { self[NoticeClient.self] = newValue }
	}
}
