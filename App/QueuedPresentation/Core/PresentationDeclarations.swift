import ComposableArchitecture
import Foundation

protocol QueuedPresentationProviding: Reducer where Body: Reducer<State, Action> {
	associatedtype PresentationIntent: QueuedPresentationIntent
	static var presentations: PresentationDeclarations<Self, PresentationIntent> { get }
}

extension QueuedPresentationProviding {
	/// Install around the feature body at TCA's reduction entry point, including in a standalone store.
	func _reduce(into state: inout State, action: Action) -> Effect<Action> {
		Self.presentations.install(Reduce(body))._reduce(into: &state, action: action)
	}
}

struct PresentationDeclarations<Feature: Reducer, Intent: QueuedPresentationIntent> {
	typealias State = Feature.State
	typealias Action = Feature.Action
	typealias Base = Reduce<State, Action>

	let owners: (State) -> [PresentationOwner<Action, Intent>]
	let install: (Base) -> Base
	let dismissingSheet: (State, Action) -> UUID?

	private init(
		dismissingSheet: @escaping (State, Action) -> UUID?,
		owners: @escaping (State) -> [PresentationOwner<Action, Intent>], install: @escaping (Base) -> Base
	) {
		self.dismissingSheet = dismissingSheet
		self.owners = owners
		self.install = install
	}

	init(_ first: Self, _ rest: Self...) {
		let declarations = [first] + rest
		self.owners = { state in declarations.flatMap { $0.owners(state) } }
		self.dismissingSheet = { state, action in
			declarations.lazy.compactMap { $0.dismissingSheet(state, action) }.first
		}
		// Nest in reverse so sibling scopes run in declaration order before the owner.
		self.install = { base in
			declarations.reversed().reduce(base) { reducer, declaration in declaration.install(reducer) }
		}
	}

	static func scope<Child: QueuedPresentationProviding>(
		state: WritableKeyPath<State, Child.State>, action: CaseKeyPath<Action, Child.Action>,
		_ child: @escaping () -> Child
	) -> Self where Child.PresentationIntent == Intent {
		let declarations = Child.presentations
		let route = AnyCasePath(action)
		return Self(dismissingSheet: { parent, action in
			route.extract(from: action).flatMap { declarations.dismissingSheet(parent[keyPath: state], $0) }
		}) { parent in
			declarations.owners(parent[keyPath: state]).map { $0.map(id: .child(state, $0.id), route.embed) }
		} install: { base in
			Base(CombineReducers {
				Scope(state, action: action) { child() }
				base
			})
		}
	}

	static func forEach<ID: Hashable, Child: QueuedPresentationProviding>(
		_ collection: WritableKeyPath<State, IdentifiedArray<ID, Child.State>>,
		action: CaseKeyPath<Action, IdentifiedAction<ID, Child.Action>>,
		_ makeChild: @escaping () -> Child
	) -> Self where Child.PresentationIntent == Intent {
		let declarations = Child.presentations
		let route = AnyCasePath(action)
		return Self(dismissingSheet: { parent, action in
			guard case let .element(id, childAction)? = route.extract(from: action),
				  let element = parent[keyPath: collection][id: id] else { return nil }
			return declarations.dismissingSheet(element, childAction)
		}) { parent in
			let elements = parent[keyPath: collection]
			return zip(elements.ids, elements).flatMap { id, element in
				declarations.owners(element).map { owner in
					owner.map(id: .element(collection, id, owner.id)) { route.embed(.element(id: id, action: $0)) }
				}
			}
		} install: { base in
			Base(base.forEach(collection, action: action) { makeChild() })
		}
	}
}

extension PresentationDeclarations where Action: CasePathable {
	static func inline<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Value) -> Intent
	) -> Self {
		presentation(storage, action: action, intent: intent, makeDestination: { $0 })
	}

	static func inline<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>, intent: Intent
	) -> Self {
		inline(storage, action: action, intent: { _, _ in intent })
	}

	static func toast<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Value) -> Intent
	) -> Self {
		presentation(storage, action: action, intent: intent, makeDestination: { $0 })
	}

	static func toast<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>, intent: Intent
	) -> Self {
		toast(storage, action: action, intent: { _, _ in intent })
	}

	static func alert<LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<AlertState<LocalAction>>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>, intent: Intent,
		response: CaseKeyPath<Intent.Response, LocalAction>
	) -> Self {
		presentation(storage, action: action, intent: { _, _ in intent }, response: response, makeDestination: { $0 })
	}

	static func alert(
		_ storage: WritableKeyPath<State, QueuedPresentation<AlertState<Never>>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<Never>>, intent: Intent
	) -> Self {
		presentation(storage, action: action, intent: { _, _ in intent }, makeDestination: { $0 })
	}

	static func overlayAlert<Value, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>, intent: Intent,
		response: CaseKeyPath<Intent.Response, LocalAction>
	) -> Self {
		presentation(storage, action: action, intent: { _, _ in intent }, response: response, makeDestination: { $0 })
	}

	static func overlayAlert<Value>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Value>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<Never>>, intent: Intent
	) -> Self {
		presentation(storage, action: action, intent: { _, _ in intent }, makeDestination: { $0 })
	}

	static func presentation<Input, Destination, LocalAction>(
		_ storage: WritableKeyPath<State, QueuedPresentationState<Input, Destination>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Input) -> Intent, response: CaseKeyPath<Intent.Response, LocalAction>? = nil,
		makeDestination: @escaping (Input) -> Destination
	) -> Self {
		Self(storage, action: action, intent: intent, response: response) { base in
			Base(base.queuedPresentation(storage, action: action, makeDestination: makeDestination))
		}
	}

	static func sheet<Child: Reducer>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Child.State>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<Child.Action>>,
		intent: @escaping (State, Child.State) -> Intent, destination: @escaping () -> Child
	) -> Self where Action: SendableMetatype {
		let dismiss = AnyCasePath(action.appending(path: \.dismiss))
		return Self(storage, action: action, intent: intent, response: nil, dismissingSheet: { state, action in
			guard let id = dismiss.extract(from: action), state[keyPath: storage][active: id] != nil else { return nil }
			return id
		}) { base in
			Base(base.queuedPresentation(storage, action: action, destination: destination))
		}
	}

	static func sheet<Child: Reducer>(
		_ storage: WritableKeyPath<State, QueuedPresentation<Child.State>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<Child.Action>>,
		intent: Intent, destination: @escaping () -> Child
	) -> Self where Action: SendableMetatype {
		sheet(storage, action: action, intent: { _, _ in intent }, destination: destination)
	}

	private init<Input, Destination, LocalAction>(
		_ storage: KeyPath<State, QueuedPresentationState<Input, Destination>>,
		action: CaseKeyPath<Action, QueuedPresentationAction<LocalAction>>,
		intent: @escaping (State, Input) -> Intent, response: CaseKeyPath<Intent.Response, LocalAction>?,
		dismissingSheet: @escaping (State, Action) -> UUID? = { _, _ in nil },
		install: @escaping (Base) -> Base
	) {
		let route = AnyCasePath(action)
		let extract = response.map(AnyCasePath.init)
		self.dismissingSheet = dismissingSheet
		self.owners = { state in
			let value = state[keyPath: storage]
			return [PresentationOwner(
				id: .property(storage, instance: value.effectScope),
				responseCase: response,
				requests: value.entries.map { .init(id: $0.id, intent: intent(state, $0.request), source: $0.source) },
				sheetGrant: { id in value.entries.first { $0.id == id }?.sheetGrant },
				lifecycle: { route.embed(.lifecycle(id: $0, $1)) },
				respond: { id, input in extract?.extract(from: input).map { route.embed(.presented(id: id, $0)) } }
			)]
		}
		self.install = install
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
	let sheetGrant: (UUID) -> QueuedSheetGrant?
	let lifecycle: (UUID, QueuedPresentationLifecycle) -> Action
	let respond: (UUID, Intent.Response) -> Action?

	func map<Parent>(id: PresentationOwnerID, _ embed: @escaping (Action) -> Parent) -> PresentationOwner<Parent, Intent> {
		.init(id: id, responseCase: responseCase, requests: requests, sheetGrant: sheetGrant,
			  lifecycle: { embed(lifecycle($0, $1)) },
			  respond: { respond($0, $1).map(embed) })
	}
}
