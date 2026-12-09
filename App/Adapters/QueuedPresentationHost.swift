import ComposableArchitecture
import SwiftUI

/// A child supplies the view for one destination ID. SwiftUI keeps the factory inside this room's view tree.
struct QueuedViewDeclaration {
	let site: PresentationSource
	let render: @MainActor (StoreOf<PresentationQueueFeature>, PresentationQueueFeature.Request) -> AnyView
}

private struct QueuedViewsKey: PreferenceKey {
	static var defaultValue: [UUID: QueuedViewDeclaration] { [:] }

	static func reduce(value: inout [UUID: QueuedViewDeclaration], nextValue: () -> [UUID: QueuedViewDeclaration]) {
		value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
	}
}

extension View {
	/// Collect descendant declarations and mount the views granted by this queue.
	func queuedPresentationHost(_ queue: StoreOf<PresentationQueueFeature>, isSelected: Bool = true) -> some View {
		modifier(QueuedPresentationHost(queue: queue, isSelected: isSelected))
	}

	func registerQueuedViews<Items: Collection, Content: View>(
		_ items: Items, fileID: String, line: UInt,
		@ViewBuilder render: @escaping @MainActor (Items.Element, StoreOf<PresentationQueueFeature>, PresentationQueueFeature.Request) -> Content
	) -> some View where Items.Element: Identifiable, Items.Element.ID == UUID {
		let site = PresentationSource(fileID: fileID, line: line)
		var additions: [UUID: QueuedViewDeclaration] = [:]
		for item in items {
			additions[item.id] = QueuedViewDeclaration(site: site) { queue, grant in
				AnyView(render(item, queue, grant))
			}
		}
		return transformPreference(QueuedViewsKey.self) { declarations in
			declarations.merge(additions, uniquingKeysWith: { first, _ in first })
		}
	}
}

private struct QueuedPresentationHost: ViewModifier {
	let queue: StoreOf<PresentationQueueFeature>
	let isSelected: Bool
	@State private var visibleOverlayID: UUID?
	@State private var isMounted = false

	func body(content: Content) -> some View {
		content
			.accessibilityHidden(isSelected && visibleOverlayID != nil && visibleOverlayID == queue.activeModal?.id)
			.overlayPreferenceValue(QueuedViewsKey.self) { declarations in
				let presenterIDs: Set<UUID> = isSelected ? Set(declarations.keys) : []
				ZStack {
					Color.clear.allowsHitTesting(false).accessibilityHidden(true)
					if isSelected {
						ToastLane(queue: queue, placement: .top, declarations: declarations)
						ToastLane(queue: queue, placement: .bottom, declarations: declarations)
						if let grant = queue.activeModal {
							QueuedModalSlot(queue: queue, grant: grant, declaration: declarations[grant.id], visibleOverlayID: $visibleOverlayID)
								.id(grant.id)
						}
					}
				}
				// Selection can change while SwiftUI keeps this page mounted.
				.onAppear {
					isMounted = true
					report(presenterIDs)
				}
				.onChange(of: presenterIDs) { _, ids in
					if isMounted { report(ids) }
				}
				.onDisappear {
					isMounted = false
					report([])
				}
			}
			// A room consumes its own preferences, even when another host wraps it.
			.transformPreference(QueuedViewsKey.self) { $0.removeAll() }
	}

	private func report(_ ids: Set<UUID>) {
		if queue.availablePresenterIDs != ids {
			queue.send(.presentersChanged(ids))
		}
	}
}

private struct QueuedModalSlot: View {
	let queue: StoreOf<PresentationQueueFeature>
	let grant: PresentationQueueFeature.Request
	let declaration: QueuedViewDeclaration?
	@Binding var visibleOverlayID: UUID?

	// The child can clear its state or leave the view tree before UIKit finishes dismissing the sheet.
	@State private var mountedNative: QueuedViewDeclaration?

	var body: some View {
		if let view = declaration ?? mountedNative {
			view.render(queue, grant)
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
