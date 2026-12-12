import ComposableArchitecture
import Foundation

/// One inbox per selected workspace visit. The queue reducer owns admission and slot state.
/// A client captured by a delayed effect keeps its originating visit, even after a tab switch.
final class NoticeVisit: Sendable {
	enum Command: Equatable, Sendable {
		case submit(UUID, WorkspaceNotice, PresentationSource)
		case withdraw(UUID)
		case clearOffline
	}

	private struct Replies {
		var isOpen = true
		var waiting: [UUID: CheckedContinuation<NoticeOutcome, Never>] = [:]
	}

	let commands: AsyncStream<Command>
	private let grants: SharedReader<[String: NoticeScreenFeature.Queue.InlineGrant]>
	private let input: AsyncStream<Command>.Continuation
	private let replies = LockIsolated(Replies())

	init(grants: SharedReader<[String: NoticeScreenFeature.Queue.InlineGrant]>) {
		self.grants = grants
		(commands, input) = AsyncStream.makeStream()
	}

	var client: NoticeClient {
		NoticeClient(
			submit: { [self] notice, site in input.yield(.submit(UUID(), notice, site)) },
			awaitResponse: { [self] notice, site in await request(notice, site: site) },
			clearOffline: { [self] in input.yield(.clearOffline) }
		).reading(grants)
	}

	private func request(_ notice: WorkspaceNotice, site: PresentationSource) async -> NoticeOutcome {
		let id = UUID()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { reply in
				replies.withValue { state in
					guard state.isOpen, !Task.isCancelled else {
						reply.resume(returning: .ended(state.isOpen ? .withdrawn : .offscreen))
						return
					}
					state.waiting[id] = reply
					input.yield(.submit(id, notice, site))
				}
			}
		} onCancel: { [self] in
			replies.withValue { state in
				guard let reply = state.waiting.removeValue(forKey: id) else { return }
				input.yield(.withdraw(id))
				reply.resume(returning: .ended(.withdrawn))
			}
		}
	}

	func resolve(_ id: UUID, with result: NoticeOutcome) {
		replies.withValue { $0.waiting.removeValue(forKey: id) }?.resume(returning: result)
	}

	func close() {
		let outstanding = replies.withValue { state in
			state.isOpen = false
			defer { state.waiting.removeAll() }
			return Array(state.waiting.values)
		}
		input.finish()
		for reply in outstanding { reply.resume(returning: .ended(.offscreen)) }
	}
}
