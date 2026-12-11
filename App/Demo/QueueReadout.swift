import ComposableArchitecture
import SwiftUI

struct QueueReadout: View {
	let store: StoreOf<StreamPresentationQueue>

	var body: some View {
		ExampleSection("This room’s queue") {
			VStack(alignment: .leading, spacing: 6) {
				LabeledContent("Top toast", value: store.activeToasts[.top]?.intent.title ?? "None")
				LabeledContent("Bottom toast", value: store.activeToasts[.bottom]?.intent.title ?? "None")
				LabeledContent("Sheet or alert", value: store.activeModal?.intent.title ?? "None")
				LabeledContent("Room header", value: store.activeInline[StreamPresentationIntent.roomHeaderSlot]?.intent.title ?? "None")
				LabeledContent("Waiting", value: "\(store.pending.count)")
				if !store.pending.isEmpty {
					let titles = store.pending.prefix(3).map(\.intent.title).joined(separator: ", ")
					let remaining = store.pending.count - min(store.pending.count, 3)
					Text(remaining > 0 ? "\(titles), and \(remaining) more" : titles)
						.foregroundStyle(.secondary)
				}
			}
			.font(.subheadline.monospacedDigit())
			DisclosureGroup("Recent events") {
				if store.events.isEmpty {
					Text("No requests yet.").font(.footnote).foregroundStyle(.secondary)
				} else {
					ForEach(Array(store.events.suffix(8).enumerated().reversed()), id: \.offset) { entry in
						VStack(alignment: .leading, spacing: 2) {
							Text(entry.element.summary)
							Text(entry.element.diagnostics).foregroundStyle(.secondary)
						}
						.font(.caption.monospaced())
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.vertical, 2)
						.accessibilityElement(children: .combine)
					}
				}
			}
			.font(.subheadline.weight(.medium))
		}
	}
}
