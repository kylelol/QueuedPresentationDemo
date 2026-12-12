import ComposableArchitecture
import SwiftUI

/// The value and callbacks for the current turn at this inline location.
@MainActor
struct QueuedInlineItem<Value, Action>: Identifiable {
	let id: UUID
	let value: Value
	let send: (Action) -> Void
	let dismiss: () -> Void
}

extension View {
	/// Transform a stable view in place. The transform also runs while the slot is empty.
	func queuedInline<Value, Action, Result: View>(
		item: QueuedPresentationScope<Value, Action>, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Self, QueuedInlineItem<Value, Action>?) -> Result
	) -> some View {
		InlinePresenter<Value, Action, Result>(
			entries: { _ in item.entries() },
			send: { id, action in item.store(id)?.send(action) },
			site: .init(fileID: fileID, line: line)
		) { active in
			content(self, active)
		}
	}

	/// The feature supplies its granted value. The host supplies only IDs for mount and dismissal.
	func queuedInline<Value, Result: View>(
		slot: String, value: Value?, fileID: String = #fileID, line: UInt = #line,
		@ViewBuilder content: @escaping (Self, QueuedInlineItem<Value, Never>?) -> Result
	) -> some View {
		InlinePresenter<Value, Never, Result>(
			entries: { host in
				guard let ids = host?.slotIDs(slot) else { return [] }
				var entries = ids.pending.map { QueuedDestination<Value>(id: $0, value: nil) }
				if let id = ids.active { entries.append(.init(id: id, value: value)) }
				return entries
			},
			send: { _, _ in },
			site: .init(fileID: fileID, line: line)
		) { active in
			content(self, active)
		}
	}
}

extension EnvironmentValues {
	@Entry var inlinePresentationHost: InlinePresentationHost?
}

/// The nearest selected screen supplies these operations while the child owns the layout.
@MainActor
struct InlinePresentationHost {
	let slotIDs: (String) -> (pending: [UUID], active: UUID?)
	let grantID: (UUID) -> UUID?
	let appear: (UUID, UUID, PresentationSource) -> Void
	let finish: (UUID) -> Void

	init<Intent>(_ queue: StoreOf<PresentationQueueFeature<Intent>>) {
		slotIDs = { slot in
			let pending = queue.pending.compactMap { $0.kind == .inline(slot) ? $0.id : nil }
			return (pending, queue.inlineGrants[slot]?.request.id)
		}
		grantID = { id in
			guard queue.visibility == .selected else { return nil }
			return queue.state.inlineGrantID(for: id)
		}
		appear = { id, grant, site in queue.send(.inlineAppeared(id: id, grantID: grant, site: site)) }
		finish = { queue.send(.finished($0)) }
	}
}

private struct InlinePresenter<Value, Action, Result: View>: View {
	@Environment(\.inlinePresentationHost) private var host
	let entries: (InlinePresentationHost?) -> [QueuedDestination<Value>]
	let send: (UUID, Action) -> Void
	let site: PresentationSource
	@ViewBuilder let content: (QueuedInlineItem<Value, Action>?) -> Result

	var body: some View {
		let entries = entries(host)
		let active = entries.lazy.compactMap(resolve).first
		let declarations = Dictionary(uniqueKeysWithValues: entries.map {
			($0.id, QueuedViewDeclaration(site: site, canRender: false, render: nil))
		})
		content(active?.item)
			.advertiseQueuedViews(declarations)
			.onChange(of: active?.item.id, initial: true) { _, _ in
				if let active { host?.appear(active.requestID, active.item.id, site) }
			}
	}

	private func resolve(_ entry: QueuedDestination<Value>) -> (requestID: UUID, item: QueuedInlineItem<Value, Action>)? {
		guard let value = entry.value, let host, let grantID = host.grantID(entry.id) else { return nil }
		let id = entry.id
		let item = QueuedInlineItem<Value, Action>(id: grantID, value: value, send: { action in
			guard host.grantID(id) == grantID else { return }
			send(id, action)
		}, dismiss: {
			guard host.grantID(id) == grantID else { return }
			host.finish(id)
		})
		return (id, item)
	}
}
