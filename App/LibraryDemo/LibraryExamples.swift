import SwiftUI

struct LibraryExamples: View {
	let run: (LibraryExample) -> Void

	var body: some View {
		ExampleSection("Queue examples") {
			ExampleAction("Show 3 toasts at once", "Top, center and bottom each get a toast. Dismiss any one independently.", icon: "rectangle.stack") {
				run(.threeAtOnce)
			}
			Divider()
			ExampleAction("Queue 3 bottom toasts", "Three messages take turns in the same spot. Tap × to advance early.", icon: "list.number") {
				run(.threeInOrder)
			}
			Divider()
			ExampleAction("Toast then sheet", "Dismiss the toast or wait four seconds for the sheet.", icon: "rectangle.bottomhalf.inset.filled") {
				run(.thenSheet(.toast))
			}
			Divider()
			ExampleAction("Overlay then sheet", "Close Activity history to give the sheet its turn.", icon: "square.stack") {
				run(.thenSheet(.history))
			}
		}
	}
}

struct SequenceSheet: View {
	let after: SheetPredecessor
	let done: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 20) {
			Text("Sequence complete").font(.title.bold())
			Label(after == .toast ? "Toast finished" : "Activity history closed", systemImage: "checkmark.circle.fill")
				.foregroundStyle(.teal)
			Label("Sheet presented", systemImage: "rectangle.bottomhalf.inset.filled")
			Text("Both requests were queued together. The sheet waited for the \(after == .toast ? "toast" : "overlay") to close.")
				.foregroundStyle(.secondary)
			Button("Done", action: done)
				.buttonStyle(.borderedProminent)
				.controlSize(.large)
		}
		.padding(24)
		.frame(maxWidth: .infinity, alignment: .leading)
		.presentationDetents([.medium, .large])
		.presentationDragIndicator(.visible)
	}
}
