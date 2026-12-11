import ComposableArchitecture
import Foundation

/// A reducer and the presentation declarations visible to its enclosing screen.
struct QueuedReducer<State, Action, Intent: QueuedPresentationIntent>: Reducer {
	let base: Reduce<State, Action>
	let owners: (State) -> [PresentationOwner<Action, Intent>]

	init(_ reduce: @escaping (inout State, Action) -> Effect<Action>) {
		self.init(base: Reduce(reduce), owners: { _ in [] })
	}

	init(base: some Reducer<State, Action>, owners: @escaping (State) -> [PresentationOwner<Action, Intent>]) {
		self.base = Reduce(base)
		self.owners = owners
	}

	var body: some Reducer<State, Action> { base }

	func queuedPresentation<Input, Destination, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentationState<Input, Destination>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Input) -> Intent,
		response: CaseKeyPath<Intent.Response, LocalAction>? = nil,
		makeDestination: @escaping (Input) -> Destination
	) -> Self where Action: CasePathable {
		register(storage, action: action, intent: intent, response: response,
				 base: base.queuedPresentation(storage, action: action, makeDestination: makeDestination))
	}

	func queuedPresentation<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Value) -> Intent,
		response: CaseKeyPath<Intent.Response, LocalAction>? = nil
	) -> Self where Action: CasePathable {
		queuedPresentation(storage, action: action, intent: intent, response: response, makeDestination: { $0 })
	}

	func queuedPresentation<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: Intent,
		response: CaseKeyPath<Intent.Response, LocalAction>? = nil
	) -> Self where Action: CasePathable {
		queuedPresentation(storage, action: action, intent: { _, _ in intent }, response: response)
	}

	func queuedPresentation<Child: Reducer>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Child.State>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<Child.Action>>,
		intent: @escaping (State, Child.State) -> Intent,
		destination: () -> Child
	) -> Self where Action: CasePathable & SendableMetatype {
		register(storage, action: action, intent: intent, response: nil,
				 base: base.queuedPresentation(storage, action: action, destination: destination))
	}

	private func register<Input, Destination, LocalAction>(
		_ storage: KeyPath<State, QueuedPresentationState<Input, Destination>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Input) -> Intent,
		response: CaseKeyPath<Intent.Response, LocalAction>?,
		base: some Reducer<State, Action>
	) -> Self {
		let route = AnyCasePath(action)
		let extract = response.map(AnyCasePath.init)
		return Self(base: base) { state in
			let value = state[keyPath: storage]
			let owner = PresentationOwner<Action, Intent>(
				id: .property(storage, instance: value.effectScope),
				responseCase: response,
				requests: value.entries.map { .init(id: $0.id, intent: intent(state, $0.request), source: $0.source) },
				lifecycle: { route.embed(.lifecycle(id: $0, $1)) },
				respond: { id, input in extract?.extract(from: input).map { route.embed(.presented(id: id, $0)) } }
			)
			return owners(state) + [owner]
		}
	}
}

/// Copied feature state can share a wrapper instance ID. The composition path distinguishes
/// siblings, and the instance ID distinguishes a replacement at the same path.
indirect enum PresentationOwnerID: Hashable {
	case property(AnyKeyPath, instance: UUID)
	case child(AnyKeyPath, PresentationOwnerID)
	case element(AnyKeyPath, AnyHashable, PresentationOwnerID)
}

/// Return actions exist only during reduction. Queue state keeps their owner's identity.
struct PresentationOwner<Action, Intent: QueuedPresentationIntent> {
	let id: PresentationOwnerID
	let responseCase: PartialCaseKeyPath<Intent.Response>?
	let requests: [PresentationQueueFeature<Intent>.Request]
	let lifecycle: (UUID, QueuedPresentationLifecycle) -> Action
	let respond: (UUID, Intent.Response) -> Action?

	func map<Parent>(id: PresentationOwnerID, _ embed: @escaping (Action) -> Parent) -> PresentationOwner<Parent, Intent> {
		.init(id: id, responseCase: responseCase, requests: requests,
			  lifecycle: { embed(lifecycle($0, $1)) },
			  respond: { respond($0, $1).map(embed) })
	}
}

/// Scope the reducer using TCA, and lift its declarations through the same action path.
func QueuedScope<State, Action, Child: Reducer, Intent>(
	state: WritableKeyPath<State, Child.State>, action: CaseKeyPath<Action, Child.Action>,
	_ makeChild: () -> Child
) -> QueuedReducer<State, Action, Intent>
where Child.Body == QueuedReducer<Child.State, Child.Action, Intent> {
	let feature = makeChild()
	let child = feature.body
	let route = AnyCasePath(action)
	return QueuedReducer(base: Scope(state: state, action: action) { feature }) { parent in
		child.owners(parent[keyPath: state]).map { $0.map(id: .child(state, $0.id), route.embed) }
	}
}

extension QueuedReducer {
	func forEachQueued<ID: Hashable, Child: Reducer>(
		_ collection: WritableKeyPath<State, IdentifiedArray<ID, Child.State>>,
		action: CaseKeyPath<Action, IdentifiedAction<ID, Child.Action>>,
		_ makeChild: () -> Child
	) -> QueuedReducer<State, Action, Intent>
	where Child.Body == QueuedReducer<Child.State, Child.Action, Intent> {
		let feature = makeChild()
		let child = feature.body
		let route = AnyCasePath(action)
		return QueuedReducer(base: base.forEach(collection, action: action) { feature }) { parent in
			let elements = parent[keyPath: collection]
			return owners(parent) + zip(elements.ids, elements).flatMap { id, element in
				child.owners(element).map { owner in
					owner.map(id: .element(collection, id, owner.id)) { route.embed(.element(id: id, action: $0)) }
				}
			}
		}
	}
}

@resultBuilder
enum QueuedReducerBuilder<State, Action, Intent: QueuedPresentationIntent> {
	typealias Component = QueuedReducer<State, Action, Intent>

	static func buildExpression(_ component: Component) -> Component { component }

	static func buildBlock(_ components: Component...) -> Component {
		let base = Reduce<State, Action> { state, action in
			.merge(components.map { $0.base._reduce(into: &state, action: action) })
		}
		return Component(base: base) { state in components.flatMap { $0.owners(state) } }
	}
}
