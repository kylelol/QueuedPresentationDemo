import SwiftUI

struct DefaultToastBadge: View {
	let message: String

	var body: some View {
		Label(message, systemImage: "info.circle.fill")
			.font(.subheadline.weight(.semibold))
			.padding(.horizontal, 18)
			.padding(.vertical, 12)
			.background(.regularMaterial, in: Capsule())
			.shadow(color: .black.opacity(0.16), radius: 8, y: 3)
			.allowsHitTesting(false)
	}
}
