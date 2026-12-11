import ComposableArchitecture
import Foundation

@Reducer
struct StreamPagesFeature {
	@ObservableState
	struct State: Equatable {
		var pages: IdentifiedArrayOf<StreamFeature.State>
		var selectedID: UUID
		var tabVisible = true
		var selectionAfterDismissal: UUID?

		init() {
			let first = StreamFeature.State(title: "Room A")
			var second = StreamFeature.State(title: "Room B")
			second.queue.visibility = .offscreen
			pages = [first, second]
			selectedID = first.id
		}
	}

	enum Action {
		case appeared, tabHidden
		case select(UUID)
		case pages(IdentifiedActionOf<StreamFeature>)
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case .appeared:
				state.tabVisible = true
				if state.selectionAfterDismissal == nil { state.pages[id: state.selectedID]?.queue.visibility = .selected }
				return .send(.pages(.element(id: state.selectedID, action: .queue(.resumeAdmissions))))

			case .tabHidden:
				state.tabVisible = false
				state.selectionAfterDismissal = nil
				state.pages[id: state.selectedID]?.queue.visibility = .awaitingDismissal
				return state.pages[id: state.selectedID]?.queue.mountedModalID == nil ? endSelectedVisit(state) : .none

			case let .select(id):
				guard state.tabVisible, state.pages[id: id] != nil else { return .none }
				if id == state.selectedID {
					guard state.selectionAfterDismissal != nil else { return .none }
					return activate(id, in: &state)
				}
				state.selectionAfterDismissal = id
				state.pages[id: state.selectedID]?.queue.visibility = .awaitingDismissal
				if state.pages[id: state.selectedID]?.queue.mountedModalID != nil { return .none }
				return endSelectedVisit(state)

			case .pages:
				if !state.tabVisible, let outgoing = state.pages[id: state.selectedID],
				   outgoing.queue.visibility == .awaitingDismissal, outgoing.queue.mountedModalID == nil {
					return endSelectedVisit(state)
				}
				guard let target = state.selectionAfterDismissal,
					  let outgoing = state.pages[id: state.selectedID] else { return .none }
				if outgoing.queue.visibility == .offscreen { return activate(target, in: &state) }
				guard outgoing.queue.activeModal == nil else { return .none }
				return endSelectedVisit(state)
			}
		}
		.forEach(\.pages, action: \.pages) { StreamFeature() }
	}

	private func endSelectedVisit(_ state: State) -> Effect<Action> {
		.send(.pages(.element(id: state.selectedID, action: .queue(.endVisit))))
	}

	private func activate(_ id: UUID, in state: inout State) -> Effect<Action> {
		state.selectionAfterDismissal = nil
		state.selectedID = id
		state.pages[id: id]?.queue.visibility = .selected
		return .send(.pages(.element(id: id, action: .queue(.resumeAdmissions))))
	}
}
