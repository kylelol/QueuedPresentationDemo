import ComposableArchitecture
import Foundation

/// Events for one occurrence. Use Never when a destination only needs lifecycle callbacks.
@CasePathable
enum QueuedPresentationAction<Action> {
	case dismiss(id: UUID)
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
			case let .dismiss(id):
				guard state[keyPath: storage][active: id] != nil else { return .none }
				let effect = self._reduce(into: &state, action: action)
				state[keyPath: storage].remove(id)
				return effect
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
		let path = AnyCasePath(route)
		let parent = queuedPresentation(storage, action: route, makeDestination: { $0 })
		return Reduce<State, Action> { state, action in
			let before = state[keyPath: storage]
			var childEffect: Effect<Action> = .none
			if case let .presented(id, childAction) = action[case: route],
			   let (grant, isNew) = state[keyPath: storage].sheetGrant(for: id) {
				state[keyPath: storage].update(id: id) { destination in
					let effect = child.dependency(\.dismiss, grant.dismiss)
						._reduce(into: &destination, action: childAction)
						.map { path.embed(.presented(id: id, $0)) }
					childEffect = grant.scope(effect)
				}
				if isNew { childEffect = .merge(grant.onDismiss { path.embed(.dismiss(id: id)) }, childEffect) }
			}
			let parentEffect = parent._reduce(into: &state, action: action)
			let after = state[keyPath: storage]
			if case let .presented(id, _) = action[case: route], after[active: id] == nil { childEffect = .none }
			let cancellations = before.entries.compactMap { entry -> Effect<Action>? in
				guard let grant = entry.sheetGrant, !after.entries.contains(where: { $0.sheetGrant === grant })
				else { return nil }
				grant.invalidate()
				return .cancel(id: grant.effectID)
			}
			return .merge([parentEffect, childEffect] + cancellations)
		}
	}
}

/// One signal per live sheet, including when the same occurrence is deferred and granted again.
/// Only the active entry owns it. A callback retained by a client does not keep the grant alive.
final class QueuedSheetGrant: Sendable {
	let effectID = UUID()
	private let signal = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
	private let isCurrent = LockIsolated(true)

	func scope<Action>(_ effect: Effect<Action>) -> Effect<Action> {
		// Register the subscription during Store.send. An async effect can otherwise
		// register its cancellation ID after another action has already dismissed this sheet.
		.publisher { _EffectPublisher(effect) }
			.cancellable(id: effectID)
	}

	var dismiss: DismissEffect {
		DismissEffect { [weak self] in
			self?.signal.continuation.yield(())
			self?.signal.continuation.finish()
		}
	}

	func onDismiss<Action>(_ action: @escaping @Sendable () -> Action) -> Effect<Action> {
		.run { @MainActor [weak self, stream = signal.stream] send in
			for await _ in stream {
				// The owning store may have revoked the grant after the signal was buffered.
				guard self?.isCurrent.value == true else { return }
				send(action())
			}
		}
		.cancellable(id: effectID)
	}

	func invalidate() {
		isCurrent.setValue(false)
		signal.continuation.finish()
	}

	deinit { signal.continuation.finish() }
}
