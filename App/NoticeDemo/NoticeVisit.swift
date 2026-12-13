import ComposableArchitecture
import Foundation

/// One inbox per selected workspace visit. The queue reducer owns admission and slot state.
/// A client captured by a delayed effect keeps its originating visit, even after a tab switch.
final class NoticeVisit: Sendable {
	enum Command: Equatable, Sendable {
		case post(WorkspaceNotice, PresentationSource)
		case request(UUID, WorkspaceNotice, PresentationSource)
		case slot(NoticeQueue.SlotEvent)
		case connectionChanged(Bool, PresentationSource)
	}

	private struct Listener {
		let notice: WorkspaceNotice
		let reply: CheckedContinuation<NoticeOutcome, Never>
	}

	private struct Replies {
		var isOpen = true
		var waiting: [UUID: Listener] = [:]
	}

	let commands: AsyncStream<Command>
	private let grants: SharedReader<NoticeGrants>
	private let input: AsyncStream<Command>.Continuation
	private let replies = LockIsolated(Replies())

	init(grants: SharedReader<NoticeGrants>) {
		self.grants = grants
		(commands, input) = AsyncStream.makeStream()
	}

	var client: NoticeClient {
		NoticeClient(
			submit: { [self] notice, site in input.yield(.post(notice, site)) },
			awaitResponse: { [self] notice, site in await request(notice, site: site) },
			report: { [self] in input.yield(.slot($0)) },
			connectionChanged: { [self] in input.yield(.connectionChanged($0, .init())) }
		).reading(grants)
	}

	private func request(_ notice: WorkspaceNotice, site: PresentationSource) async -> NoticeOutcome {
		let id = UUID()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { reply in
				replies.withValue { state in
					guard state.isOpen, !Task.isCancelled else {
						reply.resume(returning: state.isOpen ? .listenerCancelled : .ended(.offscreen))
						return
					}
					state.waiting[id] = Listener(notice: notice, reply: reply)
					input.yield(.request(id, notice, site))
				}
			}
		} onCancel: { [self] in
			replies.withValue { state in
				guard let listener = state.waiting.removeValue(forKey: id) else { return }
				// Cancelling a listener never withdraws an accepted request.
				listener.reply.resume(returning: .listenerCancelled)
			}
		}
	}

	func resolve(_ id: UUID, with result: NoticeOutcome) -> WorkspaceNotice? {
		let listener = replies.withValue { $0.waiting.removeValue(forKey: id) }
		listener?.reply.resume(returning: result)
		return listener?.notice
	}

	func close() {
		let outstanding = replies.withValue { state in
			state.isOpen = false
			defer { state.waiting.removeAll() }
			return Array(state.waiting.values)
		}
		input.finish()
		for listener in outstanding { listener.reply.resume(returning: .ended(.offscreen)) }
	}
}
