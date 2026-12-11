# Presentation queue handoff

Start with the [README](README.md) to run the standalone demo. The shortest path through the implementation is an editor’s request, the editor collection, the room’s queue grant, and the editor’s sheet modifier.

## The three reusable layers

| Code | Contract |
| --- | --- |
| [Core](App/QueuedPresentation/Core) | A feature declares an optional destination, requests one or more occurrences and receives typed lifecycle or destination actions. Plain feature payloads such as `String`, `AlertState` and draft state can all be used. |
| [Queue](App/QueuedPresentation/Queue) | `PresentationQueueFeature<Intent>` holds pending requests, active grants and deadlines. An app supplies a `QueuedPresentationIntent` with a kind and title. It can also specify priority, duplicate handling, supersession, interruption and accepted response types. |
| [SwiftUI](App/QueuedPresentation/SwiftUI) | A child declares content for its request IDs. A screen host receives those declarations, reports availability, renders granted IDs and reports presentation callbacks. |

These sources compile into the app target. Each room installs `WithPresentationQueue` and a SwiftUI host. Participating features expose a typed `static var presentations`. Parents compose those declarations through `.scope` and `.forEach`. The room supplies the scheduling policy in `StreamPresentationIntent`. [Composition primitives](App/QueuedPresentation/Core/PresentationDeclarations.swift) · [Screen boundary](App/QueuedPresentation/Queue/WithPresentationQueue.swift) · [Stream policy](App/Demo/Presentation/StreamPresentationIntent.swift)

## Trace an editor sheet

1. **Declare the destination and action.** Editor declares `@ObservationStateIgnored @QueuedPresentation var draft: EditorDraftFeature.State?` and `case draft(QueuedPresentationAction<EditorDraftFeature.Action>)`. Its static `.sheet` declaration connects those two paths, maps the request to `.edit(editor.owner)` and supplies `EditorDraftFeature()` to handle draft interactions. The wrapper owns its observable storage. [Editor reducer](App/Demo/Editor/EditorFeature.swift) · [Wrapper](App/QueuedPresentation/Core/QueuedPresentation.swift)
2. **Request an occurrence.** On `.editTapped`, Editor checks whether a save is in flight. Its request builder receives the occurrence ID from the wrapper and uses it to construct the initial draft. The projected `state.$draft.entries` contains the request, while `state.draft` stays nil until grant. An effect can request from the same reducer. For example, the save acknowledgement appends a toast after its simulated delay. [Editor reducer](App/Demo/Editor/EditorFeature.swift)
3. **Submit it to this room.** Stream composes the collection with `.forEach(\.editors, action: \.editors) { EditorFeature() }`. After each action, `WithPresentationQueue` compares the current declarations with registrations in this room’s queue. It submits new occurrences, forwards intent changes and withdraws missing occurrences. Each registration pairs the occurrence with its wrapper instance and its path through the feature tree. Two rows can start with a copy of the same empty wrapper and receive separate callbacks for the requests they create. The collection adds the editor ID to the return action. If a row’s view unmounts, its reducer still owns the request. If the editor itself is removed, a late native callback can release the slot without sending an action to a missing editor. [Stream](App/Demo/StreamFeature.swift) · [Reconciliation](App/QueuedPresentation/Queue/WithPresentationQueue.swift)
4. **Grant and render.** The editor row advertises its request ID with `.sheet(item: $store.scope(\.$draft, action: \.draft))`, even while the draft is empty. For `@QueuedPresentation`, the scoped item lets the mounted modifier read the pending IDs and look up each granted child store. For `@Presents`, TCA supplies a binding for SwiftUI’s standard sheet. SwiftUI preferences carry queued declarations up to the room host. When the queue has a free modal slot and a declaration, it grants the ID. The collection routes the grant to the requesting editor as `.draft(.lifecycle(id: id, .granted))`. The reducer modifier makes the draft available, and the row’s sheet closure receives its scoped `StoreOf<EditorDraftFeature>`. [Row](App/Demo/Editor/EditorRow.swift) · [Sheet adapter](App/QueuedPresentation/SwiftUI/QueuedSheet.swift) · [Host](App/QueuedPresentation/SwiftUI/QueuedPresentationHost.swift)
5. **Handle interactions and dismissal.** Typing sends `.textChanged(text)` on the scoped draft store. The adapter’s action path associates it with the occurrence ID. The draft reducer runs before Editor handles `.draft(.presented(id: id, …))`. Save captures the edited text, removes the request and starts a simulated acknowledgement. A native swipe produces `.dismissing`, which freezes editing. The queue releases the mounted sheet slot on its native dismissal callback. The wrapper removes only the matching entry on `.ended`, so an old callback cannot clear a replacement. [Editor reducer](App/Demo/Editor/EditorFeature.swift) · [Editor tests](Tests/EditorFeatureTests.swift)

SwiftUI reports when sheet content, a custom overlay, or a toast appears. For native alerts, SwiftUI exposes the alert binding and button callbacks. The adapter reports its mount and the queue tracks the grant and dismissal.

Effects started by a scoped destination reducer are cancelled when its occurrence loses its grant or ends. Work started by the owning feature, such as the simulated save acknowledgement, has its own lifetime.

## Read and update queued state

| State of one occurrence | Projected entry | Wrapped destination |
| --- | --- | --- |
| Waiting for a grant | Original ID and request input | `nil` |
| Granted | Same ID, active phase | Available to the owner and presenter |
| Deferred after losing its declaration | Same ID and original queue deadline | `nil` until regranted |
| Ended | Matching entry removed after the owning reducer handles the terminal action | `nil` for that occurrence |

Use `.request(value)` for one outstanding occurrence per property, or `.request { id in … }` to use the new occurrence ID in the request payload. The wrapper evaluates the builder once when the request is created. Use `.append(value)` to give each occurrence its own turn, even when the payloads compare equal. A feature can supply an existing UUID, as the native alert does with `state.$alert.request(id: alert.id, alert)`. To build the destination only on grant, declare `@QueuedPresentationState(request: Input.self)` and pass the conversion to a static `.presentation(…makeDestination:)` declaration. The modifier applies grants before calling the owner, and lets the owner inspect the entry during `.ended` before removing it. [Wrapper tests](Tests/QueuedPresentationTests.swift) · [Action tests](Tests/QueuedPresentationActionTests.swift)

For a changing prompt, keep the ID stable. When Chat receives more unread messages, it updates the input for a future grant and the active value if present. An already-visible overlay refreshes its count, and deferring then regranting it uses the latest input. [Chat](App/Demo/ChatFeature.swift) · [Chat tests](Tests/ChatPresentationTests.swift)

## Follow an alert button back to the child

ChatView attaches two different declarations to its local state.

```swift
.alert($store.scope(\.$alert, action: \.alert))
.overlayAlert(item: $store.scope(\.$unreadPrompt, action: \.unreadPrompt)) { prompt, respond, dismiss in
    UnreadMessagesCard(
        unreadCount: prompt.count,
        markAllRead: { respond(.markAllRead) },
        later: dismiss
    )
}
```

Retry belongs to the native reconnect alert. Mark All Read belongs to the overlay. The adapter uses the response case registered by that occurrence’s reducer (such as `response: \.unreadPrompt`) to wrap the local button action for the room queue. The queue checks the grant, presentation kind, dismissal status, the intent’s `accepts` policy and whether the interaction already ran. An accepted response is recorded on the queue event. Chat’s registration extracts its own response case and delivers `.presented(id: id, action)` to the owner before terminal cleanup. Chat increments its retry counter or clears its unread count. Later only dismisses. The overlay releases its slot immediately. A mounted native alert retains the slot while closing. Its adapter yields once before reporting completion because SwiftUI can clear the alert binding before invoking its button action. [View](App/Demo/ChatView.swift) · [Policy](App/Demo/Presentation/StreamPresentationIntent.swift) · [Reducer declarations](App/Demo/ChatFeature.swift) · [Native alert](App/QueuedPresentation/SwiftUI/QueuedAlert.swift)

For a custom toast, the passive modifier supplies the granted value and an occurrence-specific dismissal closure. The actionable overload gives the badge a typed action closure that sends through the store scoped to the displayed occurrence. The badge can send its own button action for the displayed toast. [Toast adapter](App/QueuedPresentation/SwiftUI/QueuedToast.swift)

## Scheduling and lifetime

- **Priority and FIFO.** The scheduler considers available presenters in high-priority order, then normal priority, preserving arrival order within a priority. A ready toast can fill the opposite edge while one edge is busy. A ready modal blocks later equal- or lower-priority toasts while it waits for both edges to clear. An urgent player sheet can interrupt visible toasts. Promoting ordinary player details preserves the original ID, position and deadline. [Scheduler](App/QueuedPresentation/Queue/PresentationQueueFeature.swift) · [Ordering tests](Tests/PresentationQueueTests.swift)
- **Occurrence identity.** The wrapper generates a fresh UUID, or the child supplies one. Each occurrence ID must be unique within the room for that visit. Each identified occurrence keeps its own place and presenter. A direct command can coalesce with an outstanding intent or promote it in place. Repeating a child’s single-occurrence `.request` preserves the existing entry.
- **Deadlines.** A pending occurrence expires 60 seconds after its original submission. A toast’s four-second display timer starts when it appears. Finishing the toast early, interrupting it or leaving the room cancels its timer. Timer identities include the queue and occurrence IDs. [Queue](App/QueuedPresentation/Queue/PresentationQueueFeature.swift)
- **Mounting.** A missing child declaration makes a pending request ineligible. The queue can admit other ready requests, then consider the missing one in priority order if the child mounts in time. Grant loss before native mount or toast appearance can restore a request to its original place. A displayed toast finishes if its presenter leaves the selected room. A mounted native modal retains its declaration and slot through dismissal. [Unmounted demo](App/Demo/Editor/UnmountedChildDemo.swift) · [Mounting tests](Tests/MountedPresenterTests.swift)
- **Screen boundaries.** Each room scopes its own store into `.queuedPresentationHost`. Hosts consume their descendant preferences. An unselected page reports an empty set even if SwiftUI preloads it. Leaving a room flushes that visit’s requests, grants, queue timers and event history. A switch waits for a mounted native modal to finish. New offscreen requests receive `.ended(.offscreen)` and disappear. The room’s ordinary feature data survives. [Page reducer](App/Demo/StreamPagesFeature.swift) · [Room tests](Tests/StreamPagesTests.swift)
- **Diagnostics.** Default file and line arguments capture the reducer’s request, append or update site and the view’s modifier site. Attaching a presenter adds the latter to the grant’s diagnostic event. This identifies the declaration even when the request originated in an effect or a different view’s button. [Source attribution tests](Tests/PresentationSourceTests.swift)

## Wire a new child

1. Make the child `@Reducer` conform to `QueuedPresentationProviding`. Pair its `@QueuedPresentation` property with a `QueuedPresentationAction` case. In `static var presentations: StreamPresentations<Self>`, give each property its action path and intent. A sheet can supply a destination reducer. An actionable native alert or overlay requires its typed `response:` case. A dismissal-only native alert pairs `AlertState<Never>` with `QueuedPresentationAction<Never>`. A dismissal-only overlay pairs its own value with `QueuedPresentationAction<Never>` and receives the value and a dismiss closure in its view modifier. [Chat](App/Demo/ChatFeature.swift) · [Editor](App/Demo/Editor/EditorFeature.swift)
2. Write a normal `var body: some ReducerOf<Self>` and apply `.queuedPresentations(Self.presentations)` to the owning reducer. The modifier installs lifecycle handling locally, so the child can process a grant in its own `TestStore`. Ordinary TCA modifiers such as `.onChange` can also produce requests. [Editor tests](Tests/EditorFeatureTests.swift) · [Composition tests](Tests/QueuedCompositionTests.swift)
3. In the immediate parent’s static declarations, use `.scope` for a stored child or `.forEach` for an identified collection. Each entry installs TCA’s corresponding reducer and forwards the child’s declared routes. Declare the branch once. The screen passes its declarations to `WithPresentationQueue`, which installs them and reconciles the resulting state after every action. Independent rooms each install their own queue. [Room tree](App/Demo/StreamFeature.swift) · [Page collection](App/Demo/StreamPagesFeature.swift)
4. Attach the view modifier to the owning child view and install one host at the screen boundary. The reducer can enqueue immediately. The view announces when an occurrence has a mounted presenter, supplies the content and forwards interactions. [Editor sheet](App/Demo/Editor/EditorRow.swift) · [Chat alerts](App/Demo/ChatView.swift)

Stream’s declarations list its immediate children. The room discovers Editor’s draft and save toast through the same collection entry.

```swift
static var presentations: StreamPresentations<Self> {
    .init(
        .scope(state: \.player, action: \.player) { PlayerFeature() },
        .scope(state: \.room, action: \.room) { RoomFeature() },
        .forEach(\.editors, action: \.editors) { EditorFeature() }
    )
}

// Inside StreamFeature.body
WithPresentationQueue(state: \.queue, action: \.queue, presentations: Self.presentations) {
    streamReducer
}
```

If a room-level reducer modifier writes a presentation request, place it inside the `WithPresentationQueue` closure. The queue then sees the write on that same action. A modifier outside the boundary runs after reconciliation.

The current adapters cover stored children and identified collections. A future optional or enum child would need its own composition adapter. Reconciliation walks the registered branches of the screen receiving the action. The page collection routes a child action to its identified room. [Composition implementation](App/QueuedPresentation/Core/PresentationDeclarations.swift)

## Where to verify a change

| Change | Verification |
| --- | --- |
| Wrapper phases, deferred construction, stale actions | [QueuedPresentationTests](Tests/QueuedPresentationTests.swift) and [QueuedPresentationActionTests](Tests/QueuedPresentationActionTests.swift) |
| Admission, deadlines, promotion, timers | [PresentationQueueTests](Tests/PresentationQueueTests.swift) |
| Identified return routes, preloaded requests, missing owners | [QueuedCompositionTests](Tests/QueuedCompositionTests.swift) |
| Owner actions and effect-driven requests | [ChatPresentationTests](Tests/ChatPresentationTests.swift), [EditorFeatureTests](Tests/EditorFeatureTests.swift) and [StreamPresentationTests](Tests/StreamPresentationTests.swift) |
| Independent rooms and offscreen cleanup | [StreamPagesTests](Tests/StreamPagesTests.swift) |
| Host mounting, custom content and an independent intent policy | [MountedPresenterTests](Tests/MountedPresenterTests.swift) |
| Automatic request and presenter locations | [PresentationSourceTests](Tests/PresentationSourceTests.swift) |
