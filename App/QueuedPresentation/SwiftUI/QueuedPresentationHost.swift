import ComposableArchitecture
import SwiftUI

struct QueuedViewDeclaration {
	let site: PresentationSource
	let canRender: Bool
	let render: (@MainActor (PresentationGrant) -> AnyView)?
}

private struct QueuedViewsKey: PreferenceKey {
	static var defaultValue: [UUID: QueuedViewDeclaration] { [:] }

	static func reduce(value: inout [UUID: QueuedViewDeclaration], nextValue: () -> [UUID: QueuedViewDeclaration]) {
		value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
	}
}

extension View {
	/// Collect descendant declarations and mount the views granted by this queue.
	func queuedPresentationHost<Intent>(_ queue: StoreOf<PresentationQueueFeature<Intent>>, isSelected: Bool = true) -> some View {
		modifier(QueuedPresentationHost(queue: queue, isSelected: isSelected))
	}

	func registerQueuedView<Item: Identifiable, Content: View>(
		_ item: Item?, fileID: String, line: UInt,
		@ViewBuilder render: @escaping @MainActor (Item, PresentationGrant) -> Content
	) -> some View where Item.ID == UUID {
		registerQueuedViews(item.map { [$0] } ?? [], fileID: fileID, line: line, render: render)
	}

	func registerQueuedViews<Items: Collection, Content: View>(
		_ items: Items, canRender: (Items.Element) -> Bool = { _ in true }, fileID: String, line: UInt,
		@ViewBuilder render: @escaping @MainActor (Items.Element, PresentationGrant) -> Content
	) -> some View where Items.Element: Identifiable, Items.Element.ID == UUID {
		let site = PresentationSource(fileID: fileID, line: line)
		var additions: [UUID: QueuedViewDeclaration] = [:]
		for item in items {
			additions[item.id] = QueuedViewDeclaration(site: site, canRender: canRender(item)) { grant in
				AnyView(render(item, grant))
			}
		}
		return advertiseQueuedViews(additions)
	}

	func advertiseQueuedViews(_ additions: [UUID: QueuedViewDeclaration]) -> some View {
		transformPreference(QueuedViewsKey.self) { declarations in
			declarations.merge(additions, uniquingKeysWith: { first, _ in first })
		}
	}
}

private struct QueuedPresentationHost<Intent: QueuedPresentationIntent>: ViewModifier {
	let queue: StoreOf<PresentationQueueFeature<Intent>>
	let isSelected: Bool
	@State private var visibleOverlayID: UUID?

	func body(content: Content) -> some View {
		content
			.environment(\.inlinePresentationHost, isSelected ? InlinePresentationHost(queue) : nil)
			.accessibilityHidden(isSelected && visibleOverlayID != nil && visibleOverlayID == queue.activeModal?.id)
			.overlayPreferenceValue(QueuedViewsKey.self) { declarations in
				let presenterIDs: Set<UUID> = isSelected ? Set(declarations.keys) : []
				ZStack {
					// SwiftUI can throttle both onChange and task(id:) during a burst.
					// Remount only this reporter, keeping the visible presentations alive.
					Color.clear
						.allowsHitTesting(false)
						.accessibilityHidden(true)
						.task {
							await Task.yield()
							guard !Task.isCancelled else { return }
							report(presenterIDs)
						}
						.id(presenterIDs)
					if isSelected {
						ForEach(ToastPlacement.allCases, id: \.self) { placement in
							ToastLane(queue: queue, placement: placement, declarations: declarations)
						}
						if let grant = queue.activeModal {
							QueuedModalSlot(queue: queue, grant: grant, declaration: declarations[grant.id], visibleOverlayID: $visibleOverlayID)
								.id(grant.id)
						}
					}
				}
				.onDisappear { report([]) }
			}
			// A host consumes its own preferences, even when another host wraps it.
			.transformPreference(QueuedViewsKey.self) { $0.removeAll() }
	}

	private func report(_ ids: Set<UUID>) {
		if queue.availablePresenterIDs != ids {
			queue.send(.presentersChanged(ids))
		}
	}
}

private struct QueuedModalSlot<Intent: QueuedPresentationIntent>: View {
	let queue: StoreOf<PresentationQueueFeature<Intent>>
	let grant: PresentationQueueFeature<Intent>.Request
	let declaration: QueuedViewDeclaration?
	@Binding var visibleOverlayID: UUID?

	// The child can clear its state or leave the view tree before UIKit finishes dismissing the sheet.
	@State private var mountedNative: QueuedViewDeclaration?

	var body: some View {
		if let view = declaration.flatMap({ $0.canRender ? $0 : nil }) ?? mountedNative, let render = view.render {
			render(PresentationGrant(queue, id: grant.id))
				.onAppear {
					if grant.kind == .overlayAlert {
						visibleOverlayID = grant.id
					} else {
						mountedNative = view
					}
					queue.send(.presenterAttached(grant.id, at: view.site))
				}
				.onDisappear {
					if visibleOverlayID == grant.id { visibleOverlayID = nil }
				}
		}
	}
}
