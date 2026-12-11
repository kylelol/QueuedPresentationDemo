import ComposableArchitecture

@Reducer
struct ChannelFeature: QueuedPresentationProviding {
	struct ExampleToast: Equatable, Sendable {
		let placement: ToastPlacement
		let number: Int

		var title: String { "\(placement == .top ? "Top" : "Bottom") toast \(number)" }
	}

	@ObservableState
	struct State: Equatable {
		var chat = ChatFeature.State()
		var toastCounts: [ToastPlacement: Int] = [:]
		@ObservationStateIgnored @QueuedPresentation var exampleToast: ExampleToast?
		var lastToastLifecycle: QueuedPresentationLifecycle?
		@ObservationStateIgnored @QueuedPresentation var toast: String?
		@ObservationStateIgnored @QueuedPresentation var activityToast: String?
	}

	enum Action {
		case chat(ChatFeature.Action)
		case queueToast(ToastPlacement)
		case exampleToast(QueuedPresentationAction<Never>)
		case toast(QueuedPresentationAction<Never>)
		case activityToast(QueuedPresentationAction<Never>)
		case messagePinned, queueThreeToasts, visitEnded
	}

	static var presentations: StreamPresentations<Self> {
		.init(
			.scope(state: \.chat, action: \.chat) { ChatFeature() },
			.toast(\.$exampleToast, action: \.exampleToast, intent: { _, toast in .exampleToast(toast) }),
			.toast(\.$toast, action: \.toast, intent: .messagePinned),
			.toast(\.$activityToast, action: \.activityToast, intent: { _, message in .activity(message) })
		)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .queueToast(edge):
				state.toastCounts[edge, default: 0] += 1
				state.$exampleToast.append(ExampleToast(placement: edge, number: state.toastCounts[edge, default: 0]))
			case .messagePinned:
				state.$toast.request("Message pinned to channel")
			case .queueThreeToasts:
				for message in ["Draft saved", "Attachment uploaded", "Message sent"] {
					state.$activityToast.append(message)
				}
			case .visitEnded:
				state.toastCounts.removeAll()
				state.lastToastLifecycle = nil
			case let .toast(.lifecycle(_, phase)):
				state.lastToastLifecycle = phase == .ended(.offscreen) ? nil : phase
			case .chat, .activityToast, .exampleToast, .toast:
				break
			}
			return .none
		}
		.queuedPresentations(Self.presentations)
	}
}
