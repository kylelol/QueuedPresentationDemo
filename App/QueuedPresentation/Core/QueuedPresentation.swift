import ComposableArchitecture
import Foundation

/// For a value the feature can present directly, the request and destination have the same type.
typealias QueuedPresentation<Value> = QueuedPresentationState<Value, Value>

/// Owns the identity and phase of each occurrence. Only a granted entry exposes its destination.
@propertyWrapper
@ObservableState
struct QueuedPresentationState<Request, Destination> {
	struct Entry: Identifiable {
		enum Phase {
			case requested
			case active(Destination)
		}

		let id: UUID
		fileprivate(set) var source: PresentationSource
		fileprivate(set) var request: Request
		fileprivate(set) var phase: Phase = .requested
		fileprivate(set) var sheetGrant: QueuedSheetGrant?

		var destination: Destination? {
			if case let .active(value) = phase { return value }
			return nil
		}
	}

	private(set) var entries: [Entry] = []
	let effectScope = UUID()

	init() where Request == Destination {}

	/// Choose a separate input when the destination should be constructed on grant.
	init(request: Request.Type) {}

	var projectedValue: Self {
		get { self }
		set { self = newValue }
	}

	var wrappedValue: Destination? { entries.lazy.compactMap(\.destination).first }

	/// True while this property has any waiting or granted occurrence.
	var hasRequest: Bool { !entries.isEmpty }

	/// Keep the first request while it is waiting or active.
	mutating func request(_ value: @autoclosure () -> Request, fileID: String = #fileID, line: UInt = #line) {
		guard entries.isEmpty else { return }
		append(value(), fileID: fileID, line: line)
	}

	/// Build the request with its occurrence ID only when this property has a free slot.
	mutating func request(fileID: String = #fileID, line: UInt = #line, _ makeRequest: (UUID) -> Request) {
		guard entries.isEmpty else { return }
		@Dependency(\.uuid) var uuid
		let id = uuid()
		entries.append(Entry(id: id, source: .init(fileID: fileID, line: line), request: makeRequest(id)))
	}

	mutating func request(id: UUID, _ value: Request, fileID: String = #fileID, line: UInt = #line) {
		guard entries.isEmpty else { return }
		entries.append(Entry(id: id, source: .init(fileID: fileID, line: line), request: value))
	}

	/// Uses the payload's occurrence ID and constructs it only when this property can accept a request.
	mutating func request(id: KeyPath<Request, UUID>, _ value: @autoclosure () -> Request,
						  fileID: String = #fileID, line: UInt = #line) {
		guard !hasRequest else { return }
		let payload = value()
		request(id: payload[keyPath: id], payload, fileID: fileID, line: line)
	}

	subscript(active id: UUID) -> Destination? {
		entries.first { $0.id == id }?.destination
	}

	/// Establish a dismissal scope on the sheet's first action in each grant.
	mutating func sheetGrant(for id: UUID) -> (grant: QueuedSheetGrant, isNew: Bool)? {
		guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].destination != nil
		else { return nil }
		if let existing = entries[index].sheetGrant { return (existing, false) }
		let grant = QueuedSheetGrant()
		entries[index].sheetGrant = grant
		return (grant, true)
	}

	/// Keep a changing field current while waiting, visible, and across a future regrant.
	mutating func set<Value>(_ field: WritableKeyPath<Request, Value>, to value: Value, id: UUID,
						 fileID: String = #fileID, line: UInt = #line) where Request == Destination {
		guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
		entries[index].source = .init(fileID: fileID, line: line)
		entries[index].request[keyPath: field] = value
		update(id: id) { $0[keyPath: field] = value }
	}

	mutating func update(id: UUID, _ modify: (inout Destination) -> Void) {
		guard let index = entries.firstIndex(where: { $0.id == id }),
			  var destination = entries[index].destination else { return }
		modify(&destination)
		entries[index].phase = .active(destination)
	}

	/// Equal payloads can have independent turns in the queue.
	mutating func append(_ value: Request, fileID: String = #fileID, line: UInt = #line) {
		@Dependency(\.uuid) var uuid
		let id = uuid()
		guard !entries.contains(where: { $0.id == id }) else { return }
		entries.append(Entry(id: id, source: .init(fileID: fileID, line: line), request: value))
	}

	mutating func grant(_ id: UUID) where Request == Destination {
		grant(id) { $0 }
	}

	mutating func grant(_ id: UUID, makeDestination: (Request) -> Destination) {
		guard let index = entries.firstIndex(where: { $0.id == id }),
			case .requested = entries[index].phase else { return }
		let destination = makeDestination(entries[index].request)
		entries[index].phase = .active(destination)
	}

	mutating func deferGrant(_ id: UUID) {
		guard let index = entries.firstIndex(where: { $0.id == id }),
			case .active = entries[index].phase else { return }
		entries[index].phase = .requested
		entries[index].sheetGrant = nil
	}

	/// Withdraw every waiting and active occurrence owned by this property.
	mutating func cancelAll() {
		entries.removeAll()
	}

	mutating func remove(_ id: UUID) {
		entries.removeAll { $0.id == id }
	}
}

extension QueuedPresentationState.Entry.Phase: Equatable where Destination: Equatable {}
extension QueuedPresentationState.Entry: Equatable where Request: Equatable, Destination: Equatable {
	// Source locations are diagnostics. Feature equality describes the occurrence and its contents.
	static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.id == rhs.id && lhs.request == rhs.request && lhs.phase == rhs.phase
	}
}
extension QueuedPresentationState: Equatable where Request: Equatable, Destination: Equatable {
	static func == (lhs: Self, rhs: Self) -> Bool { lhs.entries == rhs.entries }
}
