# Presentation queue handoff

This standalone SwiftUI/TCA project is a reference for integrating a presentation queue into an existing app. The integration can start with one real screen. The [adoption guide](README.md) shows the complete API using a downloads feature. The [demo walkthrough](DEMO.md) gives the simulator steps for each behavior.

The first two tabs share the download scenarios. Notice center also demonstrates a timed inline swap. Start with the [API comparison](COMPARISON.md), then compare [Feature-owned](App/FeatureOwnedDemo) with [Notice center](App/NoticeDemo). Their [common components and policy](App/LibraryDemo) are demo code. [LibraryComparisonTests](Tests/LibraryComparisonTests.swift) mounts both pages to catch behavior drift.

The integration steps below use the feature-owned API. Find the full room, editor, native sheet and alert examples in the **Queue lab** tab and [App/Demo](App/Demo). For the dependency version, trace [an inline message](DEMO.md#follow-an-inline-message-from-four-levels-down) and [a Retry response](DEMO.md#follow-a-retry-from-four-levels-down).

### Notice center ownership

- **Screen lifetime.** Each [screen reducer](App/NoticeDemo/NoticeScreenFeature.swift) composes its own queue and publishes visible grants to one `@Shared` dictionary. `@NoticeSlot` reads a single location through `SharedReader`. Install the reader dependency before constructing child state. A reducer override alone runs too late for those initializers.
- **Visit lifetime.** On entry, give the workspace reducer a fresh request client attached to those readers. Capture it when starting delayed effects. Leaving stops admission, finishes native dismissal if needed, closes the inbox and clears grants in place. The next visit retains domain data such as retry counts.
- **View lifetime.** Use `.noticeSlot(store, \.$message)` on a stable view and `store.presented(\.$message)` in the content branch. A renderer uses its local scoped store, including four levels down. Report `.onAppear { item.appeared() }.id(item.id)` in that order. Each occurrence or restored inline turn must report appearance so a timer can start and interactions can be accepted. Give each location one renderer and use a stable identifier for dynamic rows.
- **Interactions.** The [renderer](App/NoticeDemo/PresentedNotice.swift) sends events to its local `.notice` action. The reducer forwards them through `notices.report`. The [queue](App/QueuedPresentation/Queue/PresentationQueueSlots.swift) validates the turn, records the response and decides when to clear the grant. Toast animations, overlay disappearance and native sheet dismissal acknowledge completion. An inline swap finishes synchronously. The queue holds the slot through exit and any configured cooldown. The inline tip uses a five-second duration and one-second cooldown. Sheets and overlays wait for user input by default. Tests also exercise timed versions of those two components.
- **Requesters.** Use `post` for one-way notices and `request` for a terminal result. Cancelling a listener leaves its accepted request intact. Only the queue can end it. Each screen owns its timer effects, so two workspaces can use identical slot names.
- **Verification.** [NoticeDemoTests](Tests/NoticeDemo/NoticeDemoTests.swift) follows real nested actions through a screen `TestStore` and checks stale turns, user interactions, cooldowns, cancellation and isolated visits. [LibraryComparisonTests](Tests/LibraryComparisonTests.swift) mounts the actual views, including ten successive three-toast bursts with the clock frozen.

### Suggested assignment for the integration agent

> Integrate queued presentations into one screen in the target repository. Identify its existing presentation flow, TCA version and module boundaries, then port the helper as source. Start with a real sheet and a toast requested by a feature event. Keep requests, content and interactions in the owning child. Give the screen its own queue and host. Verify dismissal, ordering and effect cancellation in the target app. Report the files changed, tests and simulator flow exercised, and any product decisions needed before migrating more features.

## First integration in the receiving app

1. **Choose the screen and find its owner.** Trace one presentation from its trigger through the reducer to the existing SwiftUI modifier. Identify the parent that owns the screen’s lifetime, the immediate child scopes and an existing sheet or alert that could compete with it. For a first slice, a completion toast arriving while a sheet is open exercises both the ordinary event path and queue ordering. Existing immediate presentations can keep using TCA’s `@Presents`. A modal must participate in the same queue for the scheduler to know it occupies the slot.
2. **Bring over the helper.** Add all three folders under [App/QueuedPresentation](App/QueuedPresentation) to the existing target that owns the pilot features. The declarations have Swift’s default module-internal visibility. For features spread across modules, choose an existing shared module and expose the types, initializers, protocol requirements and modifiers those consumers actually use. The demo validates the single-module setup. [App/Demo](App/Demo) contains examples of app policy, features and views. The helper is ordinary Swift source, including its property wrapper, and requires no new package or macro target.
3. **Define the receiving app’s policy.** Give each participating presentation an intent, placement and priority. Choose which sheets can interrupt visible toasts. An actionable alert or overlay also needs an accepted response case that routes to the requesting feature. Use stable event names for titles written to diagnostics. The default logger writes event summaries publicly, and those summaries include the intent title. The sample sets a four-second toast display time and a 60-second pending lifetime. The intent controls display timing. The pending lifetime belongs to the queue. [Intent defaults](App/QueuedPresentation/Queue/QueuedPresentationIntent.swift) · [Example policy](App/Demo/Presentation/StreamPresentationIntent.swift) · [Clock and logging](App/QueuedPresentation/Queue/PresentationQueueDependencies.swift)
4. **Connect the screen once.** Give its reducer queue state, a queue action and the outer `.presentationQueue` modifier. Register each participating immediate child once through `.scope` or `.forEach`. These declarations already compose the child reducer. Attach one `.queuedPresentationHost` to the screen. The child requests from its own reducer, attaches its modifier to its own view and handles button actions locally. [Screen and child example](README.md) · [Deep child and row composition](App/Demo/StreamFeature.swift)
5. **Wire page selection if the screen is paged.** Give each page its own queue and host. Pass the actual selection into the host’s `isSelected:` argument because SwiftUI can preload adjacent pages. Selection also needs a reducer action. In the sample the outgoing page pauses admissions, waits for a mounted native modal’s dismissal, then ends the visit. New requests while offscreen are discarded. The returning page resumes with an empty queue and its domain data intact. Hiding a view reports presenter availability. The page reducer ends the visit. [Page reducer](App/Demo/StreamPagesFeature.swift) · [Host placement](App/Demo/StreamPagesScreen.swift) · [Page tests](Tests/StreamPagesTests.swift)

### Compatibility to check before expanding

The sample targets iOS 18+, Swift 6 language mode and exactly TCA 1.26.2. Compare the receiving app’s deployment target, TCA pin and module boundaries first. Two TCA implementation hooks deserve a check on version changes. `_reduce(into:action:)` installs declarations around an ordinary reducer body. `_EffectPublisher` registers a sheet’s child effects during the store send so same-turn dismissal can cancel them. The adapter also overloads SwiftUI’s store-scoped presentation modifiers. Exercise an ordinary TCA sheet alongside a queued one when validating a different toolchain. [Project settings](QueuedPresentationDemo.xcodeproj/project.pbxproj) · [Declaration tests](Tests/QueuedCompositionTests.swift) · [Cancellation tests](Tests/QueuedPresentationActionTests.swift) · [Mounted sheet tests](Tests/MountedPresenterTests.swift)

Stored children and identified collections have composition adapters. Reaching a participating child through optional state or an enum branch would require an additional adapter. The shipped presentation kinds are sheet, native alert, toast at either edge, modal-like overlay alert and content rendered in a named inline location. The app can supply custom toast and overlay content. A popover, a full-screen cover or an overlay that allows touches through to the screen needs its own presentation behavior if the receiving app uses it. [Presentation kinds](App/QueuedPresentation/Queue/QueuedPresentationIntent.swift) · [Overlay adapter](App/QueuedPresentation/SwiftUI/QueuedOverlayAlert.swift)

The queue retains event history for the current visit. Scheduling and callback validation also read that history. If the target has a long-lived screen with frequent events, measure the event count there before changing retention. Removing old entries can change duplicate detection or allow a stale response. [Queue state and event handling](App/QueuedPresentation/Queue/PresentationQueueFeature.swift)

### Prove the first screen works

| Exercise in the target app | Expected result |
| --- | --- |
| Trigger two background completions while a queued sheet is up, then close it | The sheet holds its slot through native dismissal. The two toasts on the same edge appear in arrival order. |
| Queue a normal and an urgent request behind a blocker | Once eligible, the urgent request goes first. Waiting requests at the same priority keep their relative order. |
| Use a custom overlay button, then replay the old callback after another presentation appears | The originating feature handles the valid action once. The replacement stays open. |
| Interrupt an inline status with an urgent message, then acknowledge it | The status resumes if its condition still holds. Clearing the condition during the interruption leaves the inline location empty afterward. |
| Start a long-running effect in a sheet, then dismiss it immediately | The child’s effect is cancelled, including when both actions occur in one store turn. A save started by the owning feature can finish after dismissal. |
| Request from an unmounted child, then mount it | Another eligible request can proceed. The child rejoins at its original priority and position before expiry. Mounting after expiry leaves it dismissed. |
| Switch pages with a pending request and trigger another event on the hidden page | The new page has an independent queue. The returning page has an empty queue. |

Run the checks that apply to the chosen screen through the app’s own test scheme. Port the assertions using its actual features and intent types. The PoC tests import the demo app and many use its domain as a fixture. For the visible flow, exercise the app’s actual sheet gesture or overlay button in a simulator as well as the reducer action. The [test map below](#where-to-verify-a-change) identifies the reference suites.

## The three reusable layers

| Code | Contract |
| --- | --- |
| [Core](App/QueuedPresentation/Core) | A feature declares an optional destination, requests one or more occurrences and receives typed lifecycle or destination actions. Plain feature payloads such as `String`, `AlertState` and draft state can all be used. |
| [Queue](App/QueuedPresentation/Queue) | `PresentationQueueFeature<Intent>` holds pending requests, active grants and deadlines. An app supplies a `QueuedPresentationIntent` with a kind and title. It can also specify priority, duplicate handling, supersession, interruption and accepted response types. |
| [SwiftUI](App/QueuedPresentation/SwiftUI) | Children declare their content. The screen host reports which declarations are mounted and renders sheets, alerts, toasts and overlays. Inline modifiers render a grant at the original view and report its appearance. |

These sources compile into the app target. Each room applies `.presentationQueue` to its reducer and `.queuedPresentationHost` to its view. Participating features expose a typed `static var presentations`. Parents compose those declarations through `.scope` and `.forEach`. The room supplies the scheduling policy in `StreamPresentationIntent`. [Composition primitives](App/QueuedPresentation/Core/PresentationDeclarations.swift) · [Screen boundary](App/QueuedPresentation/Queue/WithPresentationQueue.swift) · [Stream policy](App/Demo/Presentation/StreamPresentationIntent.swift)

## Trace an editor sheet

1. **Declare the destination and action.** Editor declares `@ObservationStateIgnored @QueuedPresentation var draft: EditorDraftFeature.State?` and `case draft(QueuedPresentationAction<EditorDraftFeature.Action>)`. Its static `.sheet` declaration connects those two paths, maps the request to `.edit(editor.owner)` and supplies `EditorDraftFeature()` to handle draft interactions. The wrapper owns its observable storage. [Editor reducer](App/Demo/Editor/EditorFeature.swift) · [Wrapper](App/QueuedPresentation/Core/QueuedPresentation.swift)
2. **Request an occurrence.** On `.editTapped`, Editor checks whether a save is in flight. Its request builder receives the occurrence ID from the wrapper and uses it to construct the initial draft. The projected `state.$draft.entries` contains the request, while `state.draft` stays nil until grant. An effect can request from the same reducer. For example, the save acknowledgement appends a toast after its simulated delay. [Editor reducer](App/Demo/Editor/EditorFeature.swift)
3. **Submit it to this room.** Stream composes the collection with `.forEach(\.editors, action: \.editors) { EditorFeature() }`. After each action, `.presentationQueue` compares the current declarations with registrations in this room’s queue. It submits new occurrences, forwards intent changes and withdraws missing occurrences. Each registration pairs the occurrence with its wrapper instance and its path through the feature tree. Two rows can start with a copy of the same empty wrapper and receive separate callbacks for the requests they create. The collection adds the editor ID to the return action. If a row’s view unmounts, its reducer still owns the request. If the editor itself is removed, a late native callback can release the slot without sending an action to a missing editor. [Stream](App/Demo/StreamFeature.swift) · [Reconciliation](App/QueuedPresentation/Queue/WithPresentationQueue.swift)
4. **Grant and render.** The editor row advertises its request ID with `.sheet(item: $store.scope(\.$draft, action: \.draft))`, even while the draft is empty. For `@QueuedPresentation`, the scoped item lets the mounted modifier read the pending IDs and look up each granted child store. For `@Presents`, TCA supplies a binding for SwiftUI’s standard sheet. SwiftUI preferences carry queued declarations up to the room host. When the queue has a free modal slot and a declaration, it grants the ID. The collection routes the grant to the requesting editor as `.draft(.lifecycle(id: id, .granted))`. The reducer modifier makes the draft available, and the row’s sheet closure receives its scoped `StoreOf<EditorDraftFeature>`. [Row](App/Demo/Editor/EditorRow.swift) · [Sheet adapter](App/QueuedPresentation/SwiftUI/QueuedSheet.swift) · [Host](App/QueuedPresentation/SwiftUI/QueuedPresentationHost.swift)
5. **Handle interactions and dismissal.** Typing sends `.textChanged(text)` on the scoped draft store. The adapter’s action path associates it with the occurrence ID. The draft reducer runs before Editor handles `.draft(.presented(id: id, …))`. Save captures the edited text, removes the request and starts a simulated acknowledgement. Cancel marks the draft as closing immediately and calls TCA’s dismiss dependency inside the draft. The scoped action closes only the occurrence that supplied the dependency. A native swipe produces `.dismissing`, which freezes editing. The queue releases the mounted sheet slot on its native dismissal callback. The wrapper removes only the matching entry on `.ended`, so an old callback cannot clear a replacement. [Editor reducer](App/Demo/Editor/EditorFeature.swift) · [Editor tests](Tests/EditorFeatureTests.swift)

SwiftUI reports when sheet content, a custom overlay, or a toast appears. For native alerts, SwiftUI exposes the alert binding and button callbacks. The adapter reports its mount and the queue tracks the grant and dismissal.

Each sheet grant supplies its own dismiss dependency. A callback can keep that dependency after the effect that captured it finishes. It can close the sheet while that grant is current. Deferring or ending the grant invalidates the callback, even if the queue later grants the same request again. If a parent replaces the owner directly, the screen coordinator also invalidates the old grant. The adapter subscribes to each destination effect during the store’s send, using TCA 1.26.2’s `_EffectPublisher` adapter. Ending the grant cancels that subscription even if the async work has yet to start. Work started by the owning feature, such as the simulated save acknowledgement, has its own lifetime. [Dismissal implementation](App/QueuedPresentation/Core/QueuedPresentationAction.swift) · [Grant lifetime tests](Tests/QueuedPresentationActionTests.swift)

## Read and update queued state

| State of one occurrence | Projected entry | Wrapped destination |
| --- | --- | --- |
| Waiting for a grant | Original ID and request input | `nil` |
| Granted | Same ID, active phase | Available to the owner and presenter |
| Deferred after losing its declaration | Same ID and original queue deadline | `nil` until regranted |
| Ended | Matching entry removed after the owning reducer handles the terminal action | `nil` for that occurrence |

Use `.request(value)` for one outstanding occurrence per property, or `.request { id in … }` to use the new occurrence ID in the request payload. The wrapper evaluates the builder once when the request is created. Read `.hasRequest` for a waiting or granted occurrence. Use `.cancelAll()` to withdraw all occurrences of one property or `.remove(id)` to withdraw a specific one. Use `.append(value)` to give each occurrence its own turn, even when the payloads compare equal. A feature can supply an existing UUID. Chat uses `state.$alert.request(id: \.id, AlertState { … })` to reuse the alert’s ID and build it only when a request is needed. To build the destination only on grant, declare `@QueuedPresentationState(request: Input.self)` and pass the conversion to a static `.presentation(…makeDestination:)` declaration. The declared presentation reducer applies grants before calling the owner, and lets the owner inspect the entry during `.ended` before removing it. [Wrapper tests](Tests/QueuedPresentationTests.swift) · [Action tests](Tests/QueuedPresentationActionTests.swift)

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

- **Priority and FIFO.** The scheduler considers available presenters in high-priority order, then normal priority, preserving arrival order within a priority. Top, center and bottom can each show one toast at a time. A ready modal blocks later equal- or lower-priority toasts while it waits for all occupied positions to clear. An urgent player sheet can interrupt visible toasts. Promoting ordinary player details preserves the original ID, position and deadline. [Scheduler](App/QueuedPresentation/Queue/PresentationQueueFeature.swift) · [Ordering tests](Tests/PresentationQueueTests.swift)
- **Occurrence identity.** The wrapper generates a fresh UUID, or the child supplies one. Each occurrence ID must be unique within the room for that visit. Each identified occurrence keeps its own place and presenter. A direct command can coalesce with an outstanding intent or promote it in place. Repeating a child’s single-occurrence `.request` preserves the existing entry.
- **Inline content.** A stable child view advertises its requests through the nearest host and renders its current grant in place. Each named inline slot grants one request per screen. An eligible high-priority request in that slot defers a normal request. The prior request can resume at its original position. Scoped callbacks belong to one grant, including across deferral and regrant of the same occurrence. [Inline modifier](App/QueuedPresentation/SwiftUI/QueuedInline.swift) · [Header feature](App/Demo/RoomHeaderFeature.swift)
- **Deadlines.** By default, a pending occurrence expires 60 seconds after its original submission. An intent can set `expiresWhilePending` to `false` for a condition whose owner withdraws it when it clears. A toast’s four-second display timer starts when it appears. Finishing the toast early, interrupting it or leaving the room cancels its timer. Timer identities include the queue and occurrence IDs. [Queue](App/QueuedPresentation/Queue/PresentationQueueFeature.swift)
- **Mounting.** A missing child declaration makes a pending request ineligible. The queue can admit other ready requests, then consider the missing one in priority order if the child mounts in time. Grant loss before native mount or toast appearance can restore a request to its original place. A displayed toast finishes if its presenter leaves the selected room. A mounted native modal retains its declaration and slot through dismissal. [Unmounted demo](App/Demo/Editor/UnmountedChildDemo.swift) · [Mounting tests](Tests/MountedPresenterTests.swift)
- **Screen boundaries.** Each room scopes its own store into `.queuedPresentationHost`. Hosts consume their descendant preferences. An unselected page reports an empty set even if SwiftUI preloads it. Leaving a room flushes that visit’s requests, grants, queue timers and event history. A switch waits for a mounted native modal to finish. New offscreen requests receive `.ended(.offscreen)` and disappear. The room’s ordinary feature data survives. [Page reducer](App/Demo/StreamPagesFeature.swift) · [Room tests](Tests/StreamPagesTests.swift)
- **Diagnostics.** Default file and line arguments capture the reducer’s request, append or update site and the view’s modifier site. Attaching a presenter adds the latter to the grant’s diagnostic event. This identifies the declaration even when the request originated in an effect or a different view’s button. [Source attribution tests](Tests/PresentationSourceTests.swift)

## Wire a new child

1. Make the child `@Reducer` conform to `QueuedPresentationProviding`. Pair its `@QueuedPresentation` property with a `QueuedPresentationAction` case. In `static var presentations: StreamPresentations<Self>`, give each property its action path and intent. A sheet can supply a destination reducer. An actionable native alert or overlay requires its typed `response:` case. A dismissal-only native alert pairs `AlertState<Never>` with `QueuedPresentationAction<Never>`. A dismissal-only overlay pairs its own value with `QueuedPresentationAction<Never>` and receives the value and a dismiss closure in its view modifier. [Chat](App/Demo/ChatFeature.swift) · [Editor](App/Demo/Editor/EditorFeature.swift)
2. Write a normal `var body: some ReducerOf<Self>`. The provider protocol installs its declarations around that body using TCA 1.26.2’s `_reduce(into:action:)` protocol requirement. Run the standalone and composed reducer tests when upgrading TCA. This works when the feature is used directly in a `Store` or `TestStore` and through parent scopes. A parent that only composes children can use the empty body synthesized by `@Reducer`. Ordinary TCA modifiers such as `.onChange` can also produce requests. [Editor tests](Tests/EditorFeatureTests.swift) · [Composition tests](Tests/QueuedCompositionTests.swift)
3. In the immediate parent’s static declarations, use `.scope` for a stored child or `.forEach` for an identified collection. Each entry installs TCA’s corresponding reducer and forwards the child’s declared routes. Declare the branch once. The screen passes its declarations to `.presentationQueue`, which installs them and reconciles the resulting state after every action. Independent rooms each install their own queue. [Room tree](App/Demo/StreamFeature.swift) · [Page collection](App/Demo/StreamPagesFeature.swift)
4. Attach the view modifier to the owning child view and install one host at the screen boundary. The reducer can enqueue immediately. The view announces when an occurrence has a mounted presenter, supplies the content and forwards interactions. [Editor sheet](App/Demo/Editor/EditorRow.swift) · [Chat alerts](App/Demo/ChatView.swift)

Stream’s declarations list its immediate children. The room discovers Editor’s draft and save toast through the same collection entry.

```swift
static var presentations: StreamPresentations<Self> {
    .init(
        .scope(state: \.header, action: \.header) { RoomHeaderFeature() },
        .scope(state: \.player, action: \.player) { PlayerFeature() },
        .scope(state: \.room, action: \.room) { RoomFeature() },
        .forEach(\.editors, action: \.editors) { EditorFeature() }
    )
}

// Inside StreamFeature.body
streamReducer
    .presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
```

Place room-level modifiers that create requests before `.presentationQueue` so it sees their writes on the same action. Place observers that need the updated queue after it, as Stream does for `queue.visibility`.

The current adapters cover stored children and identified collections. A future optional or enum child would need its own composition adapter. Reconciliation walks the registered branches of the screen receiving the action. The page collection routes a child action to its identified room. [Composition implementation](App/QueuedPresentation/Core/PresentationDeclarations.swift)

## Where to verify a change

The shared `QueuedPresentationDemo` scheme passed all 121 tests serially on an iPhone 17e simulator running iOS 27.2. Both download libraries have tests for three simultaneous toasts, three sequential toasts, toast and overlay transitions to a sheet, and returning during native dismissal. The earlier handoff at `17679d4` also verified the README’s Downloads example in a separate app target with a two-request ordering test. Build and test the first integration against the receiving app’s own dependency versions and module graph.

| Change | Verification |
| --- | --- |
| Matching library behavior, simultaneous and sequential toasts, native sheet transitions and workspace isolation | [LibraryComparisonTests](Tests/LibraryComparisonTests.swift) and [NoticeDemoTests](Tests/NoticeDemo/NoticeDemoTests.swift) |
| Wrapper phases, deferred construction, stale actions | [QueuedPresentationTests](Tests/QueuedPresentationTests.swift) and [QueuedPresentationActionTests](Tests/QueuedPresentationActionTests.swift) |
| Admission, deadlines, promotion, timers | [PresentationQueueTests](Tests/PresentationQueueTests.swift) |
| Identified return routes, preloaded requests, missing owners | [QueuedCompositionTests](Tests/QueuedCompositionTests.swift) |
| Owner actions and effect-driven requests | [ChatPresentationTests](Tests/ChatPresentationTests.swift), [EditorFeatureTests](Tests/EditorFeatureTests.swift) and [StreamPresentationTests](Tests/StreamPresentationTests.swift) |
| Inline priority, independent slots, reconnection and page-local state | [InlineQueueTests](Tests/InlineQueueTests.swift) and [RoomHeaderTests](Tests/RoomHeaderTests.swift) |
| Independent rooms and offscreen cleanup | [StreamPagesTests](Tests/StreamPagesTests.swift) |
| Host mounting, custom content and an independent intent policy | [MountedPresenterTests](Tests/MountedPresenterTests.swift) |
| Automatic request and presenter locations | [PresentationSourceTests](Tests/PresentationSourceTests.swift) |
