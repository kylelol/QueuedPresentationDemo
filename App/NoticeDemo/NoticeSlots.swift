import ComposableArchitecture
import SwiftUI

/// Only floating presentations live here. Inline locations belong to their own children.
struct NoticeSlots: ViewModifier {
	let store: StoreOf<NoticeWorkspaceFeature>
	let history: [DownloadActivity]
	@State private var mountedSheet: PresentedNotice?

	func body(content: Content) -> some View {
		content
			.overlay(alignment: .top) { NoticeToast(item: store.presented(\.$top), placement: .top) }
			.overlay { NoticeToast(item: store.presented(\.$center), placement: .center) }
			.overlay(alignment: .bottom) { NoticeToast(item: store.presented(\.$bottom), placement: .bottom) }
			.noticeSlot(store, \.$top)
			.noticeSlot(store, \.$center)
			.noticeSlot(store, \.$bottom)
			.accessibilityHidden(store.history != nil)
			.overlay {
				if let item = store.presented(\.$history) {
					ZStack {
						Color.black.opacity(0.24).ignoresSafeArea()
						ActivityHistoryCard(title: item.value.title, history: history) { item.send(.closeTapped) }
							.padding()
					}
					.accessibilityAddTraits(.isModal)
					.accessibilityAction(.escape) { item.send(.closeTapped) }
					.onAppear { item.appeared() }
					.onDisappear { item.exitCompleted() }
					.id(item.id)
				}
			}
			.noticeSlot(store, \.$history)
			.sheet(item: sheetBinding, onDismiss: {
				mountedSheet?.exitCompleted()
				mountedSheet = nil
			}) { item in
				if case let .exampleSheet(after) = item.value {
					SequenceSheet(after: after) { item.send(.doneTapped) }
						.onAppear {
							mountedSheet = item
							item.appeared()
						}
				}
			}
			.noticeSlot(store, \.$sheet)
	}

	private var sheetBinding: Binding<PresentedNotice?> {
		Binding(
			get: { store.presented(\.$sheet) },
			set: { if $0 == nil { mountedSheet?.send(.swiped) } }
		)
	}
}

private struct NoticeToast: View {
	let item: PresentedNotice?
	let placement: ToastPlacement
	@State private var displayed: PresentedNotice?

	var body: some View {
		ZStack {
			if let toast = displayed {
				banner(toast)
					.padding(12)
					.id(toast.id)
					.transition(transition)
					.onAppear {
						toast.appeared()
						AccessibilityNotification.Announcement(toast.value.title).post()
					}
					.accessibilityAction(.escape) { toast.send(.closeTapped) }
					.simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
						if max(abs(drag.translation.height), abs(drag.translation.width)) > 40 {
							toast.send(.swiped)
						}
					})
			}
		}
		.onChange(of: item?.id, initial: true) { _, _ in
			let previous = displayed
			withAnimation(.easeOut(duration: item == nil ? 0.16 : 0.24), completionCriteria: .removed) {
				displayed = item
			} completion: {
				previous?.exitCompleted()
			}
		}
	}

	@ViewBuilder private func banner(_ toast: PresentedNotice) -> some View {
		if case .downloadFailed = toast.value {
			DownloadFailureToast(title: toast.value.title, retry: { toast.send(.retryTapped) }, dismiss: { toast.send(.closeTapped) })
		} else {
			ActivityToast(message: toast.value.title) { toast.send(.closeTapped) }
		}
	}

	private var transition: AnyTransition {
		if UIAccessibility.isReduceMotionEnabled { return .opacity }
		switch placement {
		case .top: return .move(edge: .top).combined(with: .opacity)
		case .center: return .scale(scale: 0.92).combined(with: .opacity)
		case .bottom: return .move(edge: .bottom).combined(with: .opacity)
		}
	}
}
