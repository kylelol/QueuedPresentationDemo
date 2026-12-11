import SwiftUI

struct ActivityToast: View {
	let message: String
	let dismiss: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: "checkmark.circle.fill")
				.font(.title2)
				.foregroundStyle(.mint)
				.accessibilityHidden(true)
			Text(message).font(.headline)
			Button(action: dismiss) {
				Image(systemName: "xmark")
					.font(.subheadline.bold())
					.frame(width: 44, height: 44)
			}
			.buttonStyle(.plain)
			.accessibilityLabel("Dismiss " + message)
		}
		.padding(.horizontal, 18)
		.padding(.vertical, 2)
		.foregroundStyle(.white)
		.background(Color(red: 0.08, green: 0.20, blue: 0.23), in: RoundedRectangle(cornerRadius: 14))
	}
}
