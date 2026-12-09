import ComposableArchitecture
import SwiftUI

struct QueueReadout: View {
	let store: StoreOf<PresentationQueueFeature>

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("Presentation queue").font(.title2.bold())
			VStack(spacing: 8) {
				LabeledContent("Modal", value: modal)
				LabeledContent("Toast overlays", value: toastPositions)
				LabeledContent("Waiting", value: "\(store.pending.count)")
				LabeledContent("Alert actions", value: "\(store.interactionCount)")
			}
			.font(.subheadline.monospacedDigit())
			.padding(14)
			.background(.background, in: RoundedRectangle(cornerRadius: 12))
			if !store.events.isEmpty {
				Text("Recent events").font(.headline).padding(.top, 6)
				ForEach(Array(store.events.suffix(8).enumerated()), id: \.offset) { entry in
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.element.summary)
						Text(entry.element.diagnostics)
							.foregroundStyle(.secondary)
					}
					.font(.caption.monospaced())
					.accessibilityElement(children: .combine)
				}
			}
		}
	}

	private var toastPositions: String {
		let top = store.activeToasts[.top] != nil
		let bottom = store.activeToasts[.bottom] != nil
		switch (top, bottom) {
		case (true, true): return "Top and bottom"
		case (true, false): return "Top"
		case (false, true): return "Bottom"
		case (false, false): return "None"
		}
	}

	private var modal: String {
		switch store.activeModal?.kind {
		case .sheet: store.activeModal?.intent.title ?? "Available"
		case .alert: "Chat alert"
		case .overlayAlert: "Unread messages overlay"
		case .toast, nil: "Available"
		}
	}
}
