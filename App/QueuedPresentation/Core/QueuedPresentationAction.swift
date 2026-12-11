import ComposableArchitecture
import Foundation

/// Events for one occurrence. Use Never when a destination only needs lifecycle callbacks.
@CasePathable
enum QueuedPresentationAction<Action> {
	case lifecycle(id: UUID, QueuedPresentationLifecycle)
	case presented(id: UUID, Action)
}

extension QueuedPresentationAction.AllCasePaths {
	subscript(id id: UUID) -> AnyCasePath<QueuedPresentationAction, Action> {
		AnyCasePath(
			embed: { .presented(id: id, $0) },
			extract: {
				guard case let .presented(occurrence, action) = $0, occurrence == id else { return nil }
				return action
			}
		)
	}
}

extension QueuedPresentationAction: Equatable where Action: Equatable {}
extension QueuedPresentationAction: Sendable where Action: Sendable {}

enum QueuedPresentationLifecycle: Equatable, Sendable {
	case queued, granted, appeared, deferred, dismissing
	case ended(EndReason)

	enum EndReason: Equatable, Sendable {
		case dismissed, timedOut, expired, interrupted, withdrawn, presenterRemoved, offscreen
	}
}

extension Reducer {
	/// Apply grants before the owner handles the action. Let the owner inspect the entry on end.
	func queuedPresentation<Input, Destination, ChildAction>(
		_ storage: WritableKeyPath<State, QueuedPresentationState<Input, Destination>>,
		action route: CaseKeyPath<Action, QueuedPresentationAction<ChildAction>>,
		makeDestination: @escaping (Input) -> Destination
	) -> some Reducer<State, Action> where Action: CasePathable {
		Reduce { state, action in
			switch action[case: route] {
			case let .lifecycle(id, .granted):
				state[keyPath: storage].grant(id, makeDestination: makeDestination)
			case let .lifecycle(id, .deferred):
				state[keyPath: storage].deferGrant(id)
			case let .lifecycle(id, .ended):
				let effect = self._reduce(into: &state, action: action)
				state[keyPath: storage].remove(id)
				return effect
			case let .presented(id, _):
				guard state[keyPath: storage].entries.contains(where: { $0.id == id && $0.destination != nil })
				else { return .none }
			default: break
			}
			return self._reduce(into: &state, action: action)
		}
	}

	func queuedPresentation<Value, ChildAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action route: CaseKeyPath<Action, QueuedPresentationAction<ChildAction>>
	) -> some Reducer<State, Action> where Action: CasePathable {
		queuedPresentation(storage, action: route) { $0 }
	}

	/// Scope child reducer actions to the occurrence that created its destination store.
	func queuedPresentation<Child: Reducer>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Child.State>>,
		action route: CaseKeyPath<Action, QueuedPresentationAction<Child.Action>>,
		destination: () -> Child
	) -> some Reducer<State, Action> where Action: CasePathable & SendableMetatype {
		let child = destination()
		let path = AnyCasePath(route.appending(path: \.presented))
		let parent = queuedPresentation(storage, action: route, makeDestination: { $0 })
		return Reduce<State, Action> { state, action in
			let before = state[keyPath: storage]
			var childEffect: Effect<Action> = .none
			if case let .presented(id, childAction) = action[case: route] {
				state[keyPath: storage].update(id: id) { destination in
					childEffect = child._reduce(into: &destination, action: childAction)
						.map { path.embed((id, $0)) }
						.cancellable(id: DestinationEffectID(scope: before.effectScope, occurrence: id))
				}
			}
			let parentEffect = parent._reduce(into: &state, action: action)
			let after = state[keyPath: storage]
			if case let .presented(id, _) = action[case: route], after[active: id] == nil { childEffect = .none }
			let cancellations = before.entries.compactMap { entry -> Effect<Action>? in
				guard entry.destination != nil, after[active: entry.id] == nil else { return nil }
				return .cancel(id: DestinationEffectID(scope: before.effectScope, occurrence: entry.id))
			}
			return .merge([parentEffect, childEffect] + cancellations)
		}
	}
}

private struct DestinationEffectID: Hashable, Sendable {
	let scope: UUID
	let occurrence: UUID
}
