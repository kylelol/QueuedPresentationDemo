import SwiftUI

// Pure views keep the comparison about where state, requests and callbacks live.
struct DownloadHint: View {
	var body: some View {
		Text("Tap Check file twice, then Done to see the next message. Each file has its own inline slot. Both files share the bottom toast.")
			.font(.footnote)
			.foregroundStyle(.secondary)
	}
}

struct LibraryActions: View {
	let isOnline: Bool
	let toggleConnection: () -> Void
	let requestUpdate: () -> Void
	let showHistory: () -> Void

	var body: some View {
		Divider()
		Button(isOnline ? "Go offline" : "Reconnect", systemImage: "wifi", action: toggleConnection)
		Button("Request urgent update", systemImage: "bell.badge", action: requestUpdate)
		Button("Show activity history", systemImage: "clock.arrow.circlepath", action: showHistory)
	}
}

struct LibraryBanner: View {
	let notice: WorkspaceNotice
	let dismiss: () -> Void

	var body: some View {
		HStack {
			Label(notice.title, systemImage: notice == .offline ? "wifi.slash" : "bell.badge")
			Spacer()
			if notice == .urgentUpdate { Button("Got it", action: dismiss).buttonStyle(.bordered) }
		}
		.font(.subheadline)
	}
}

struct DownloadControls: View {
	let file: String
	let retries: Int
	let check: () -> Void
	let fail: () -> Void
	let failLater: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack {
				Text(file).font(.headline)
				Spacer()
				Text("Retries: \(retries)").font(.caption).foregroundStyle(.secondary)
			}
			ViewThatFits(in: .horizontal) {
				HStack { buttons }.fixedSize(horizontal: true, vertical: false)
				VStack(alignment: .leading) { buttons }
			}
			.buttonStyle(.bordered)
			.controlSize(.small)
		}
	}

	@ViewBuilder private var buttons: some View {
		Button("Check file", action: check).accessibilityLabel("Check \(file)")
		Button("Fail download", action: fail).accessibilityLabel("Fail \(file)")
		Button("Fail in 3s", action: failLater).accessibilityLabel("Fail \(file) in 3 seconds")
	}
}

struct FileCheckResult: View {
	let file: String
	let number: Int
	let dismiss: () -> Void

	var body: some View {
		HStack {
			Label("Check \(number) complete", systemImage: "checkmark.circle.fill").font(.subheadline)
			Spacer()
			Button("Done", action: dismiss)
				.buttonStyle(.bordered)
				.controlSize(.small)
				.accessibilityLabel("Done with check \(number) for \(file)")
		}
	}
}

struct DownloadFailureToast: View {
	let title: String
	let retry: () -> Void
	let dismiss: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: "arrow.down.circle").foregroundStyle(.orange)
			Text(title).font(.subheadline.weight(.semibold))
			Button("Retry", action: retry).buttonStyle(.borderedProminent)
			Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly)
		}
		.padding(12)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
		.shadow(radius: 4, y: 2)
	}
}

struct ActivityHistoryCard: View {
	let title: String
	let history: [DownloadActivity]
	let dismiss: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text(title).font(.title2.bold())
			if history.isEmpty {
				Text("No download activity in this workspace yet.").foregroundStyle(.secondary)
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: 12) {
						ForEach(history.reversed()) { activity in
							Text(activity.message).frame(maxWidth: .infinity, alignment: .leading)
						}
					}
				}
				.frame(maxHeight: 220)
			}
			Button("Close history", action: dismiss).buttonStyle(.borderedProminent)
		}
		.padding(22)
		.frame(maxWidth: 440, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
	}
}
