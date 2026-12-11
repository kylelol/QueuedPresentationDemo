# Queued Presentations for TCA

Let SwiftUI features share a presentation queue. A feature requests a sheet, alert, toast, or custom overlay from its reducer and supplies the content in its own view. The screen decides which request can appear next.

For example, three downloads can finish while a sheet is open. The downloads feature can request a toast for each file as it finishes. Once the sheet closes, the three toasts appear in order. The feature never needs to ask what else is on screen.

To adopt the helper in an existing TCA app, add the [QueuedPresentation sources](App/QueuedPresentation) to the app target that contains your features. The included project uses Swift 6, iOS 18+, and TCA 1.26.2.

For an agent-led integration, start with the [handoff and acceptance checks](HANDOFF.md#first-integration-in-the-receiving-app). To run the sample, open [QueuedPresentationDemo.xcodeproj](QueuedPresentationDemo.xcodeproj) and follow the [demo walkthrough](DEMO.md).

## Add a toast to a feature

Suppose your download client sends `.downloadFinished(fileName)` to a reducer. Give the feature a value to display, an action for that presentation, and a declaration connecting them. `AppPresentation` is the app’s scheduling policy, defined below.

```swift
import ComposableArchitecture
import SwiftUI

@Reducer
struct DownloadsFeature: QueuedPresentationProviding {
    @ObservableState
    struct State: Equatable {
        var completedCount = 0
        @ObservationStateIgnored @QueuedPresentation var notice: String?
    }

    enum Action {
        case downloadFinished(String)
        case notice(QueuedPresentationAction<Never>)
    }

    static var presentations: PresentationDeclarations<Self, AppPresentation> {
        .toast(\.$notice, action: \.notice, intent: .downloadFinished)
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .downloadFinished(fileName):
                state.completedCount += 1
                state.$notice.append("Downloaded \(fileName)")
            case .notice:
                break
            }
            return .none
        }
    }
}
```

`state.$notice.append(...)` gives each download its own turn. Use `.request(...)` to keep just the first outstanding request for a property, such as a sheet opened by repeated taps. Use `state.$notice.hasRequest` to check for either a waiting or granted request. The optional `state.notice` holds the value once the queue grants a turn. Conforming to `QueuedPresentationProviding` installs the declared lifecycle handling around the feature’s ordinary reducer body, including in a standalone `TestStore`.

Two types are yours to choose. The payload is a `String` here, and `Never` means there is no feature-specific button action. The feature can still handle lifecycle events such as `.granted` or `.ended(.interrupted)` through its `.notice` action. Keep both attributes on the property because `@QueuedPresentation` manages its own observation.

### Supply the view

Attach the modifier wherever the feature already has its store. The closure can return any SwiftUI view.

```swift
struct DownloadsView: View {
    @Bindable var store: StoreOf<DownloadsFeature>

    var body: some View {
        Text("Completed downloads: \(store.completedCount)")
            .toast(item: $store.scope(\.$notice, action: \.notice)) { message, dismiss in
                HStack {
                    Text(message)
                    Button("Dismiss", action: dismiss)
                }
                .padding()
                .background(.regularMaterial, in: Capsule())
            }
    }
}
```

### Close or cancel a presentation

| Intent | API |
| --- | --- |
| Close a sheet from its own reducer | Declare `@Dependency(\.dismiss) var dismiss` and return `.run { _ in await dismiss() }` from its Close action. The dependency belongs to that particular sheet. |
| Close this toast or overlay | Call the `dismiss()` closure supplied to its view. |
| Cancel everything the feature requested through one property | Call `state.$notice.cancelAll()`. This includes waiting requests and the active presentation for that property. A mounted native modal finishes closing before the next modal appears. |
| Cancel one specific request among several | Use `state.$notice.remove(id)` with that request’s ID. |

For example, a feature can cancel its reconnect alert as soon as the network recovers, even if the alert is still waiting. The feature only needs `state.$alert.cancelAll()`.

## Set up a screen’s queue

**Choose a policy.** Features refer to named intents. The app maps each intent to a presentation style and can give urgent intents higher priority. Here every download completion uses the bottom edge at normal priority.

```swift
enum AppPresentation: QueuedPresentationIntent {
    case downloadFinished

    var title: String { "Download finished" }
    var kind: QueuedPresentationKind { .toast(.bottom) }
}
```

**Connect the reducer.** The screen that owns a queue uses an ordinary `@Reducer` with its own queue state and action. Its participating children conform to `QueuedPresentationProviding`. Add each participating child to the screen’s declarations using `.scope` for a stored child or `.forEach` for an identified collection. That entry also composes the child reducer, so it takes the place of the usual TCA `Scope` or `.forEach` for that child.

```swift
@Reducer
struct LibraryFeature {
    typealias Queue = PresentationQueueFeature<AppPresentation>

    @ObservableState
    struct State: Equatable {
        var downloads = DownloadsFeature.State()
        var queue = Queue.State()
    }

    enum Action {
        case downloads(DownloadsFeature.Action)
        case queue(Queue.Action)
    }

    static var presentations: PresentationDeclarations<Self, AppPresentation> {
        .scope(state: \.downloads, action: \.downloads) { DownloadsFeature() }
    }

    var body: some ReducerOf<Self> {
        EmptyReducer()
            .presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)
    }
}
```

Use your screen’s existing `Reduce` in place of `EmptyReducer()` if it already handles actions. For deeper feature trees, each parent declares its immediate participating children. Adding a second presentation to an already connected child requires changes only in that child, provided its intent already exists in the policy.

**Attach the host.** Put one host around the views that share this queue. Child views continue to receive their ordinary feature stores.

```swift
struct LibraryView: View {
    let store: StoreOf<LibraryFeature>

    var body: some View {
        DownloadsView(store: store.scope(state: \.downloads, action: \.downloads))
            .queuedPresentationHost(store.scope(state: \.queue, action: \.queue))
    }
}
```

Give each tab or page its own queue state and host when it needs independent scheduling. Within a queue, eligible high-priority requests go first, and eligible requests of equal priority keep their arrival order. A pending request whose child view has yet to mount can wait while other requests present. If the child mounts before expiry, its request competes at its original priority and position.

## Choose a presentation

| To present | Declare in the reducer | Attach in the child view |
| --- | --- | --- |
| Toast | `.toast` with your message or model | `.toast(item:)` builds a custom badge. It receives the value and a dismiss closure, plus a typed action closure for an interactive toast. |
| Sheet | `.sheet` with the destination state, action, and reducer | `.sheet(item:)` gives the content a scoped destination store. Buttons send ordinary destination actions. |
| Native alert | `.alert` with TCA’s `AlertState<ButtonAction>` | `.alert($store.scope(...))` renders the title, message, and buttons from state. |
| Custom overlay alert | `.overlayAlert` with your own model | `.overlayAlert(item:)` builds your card. An interactive card receives its value, a typed response closure, and a dismiss closure. |

**Handle an interaction locally.** For an overlay that asks whether to retry a download, the card’s Retry button calls `respond(.retry)`. The requesting feature receives `.confirmation(.presented(id: requestID, .retry))` and can start the retry effect there. Actionable native alerts and overlay alerts also declare a `response:` case path into the app’s response enum and implement `accepts(_:)` on the intent so the queue can validate and route that response. A dismissal-only card can use `Never` and call `dismiss()`. [Working overlay declaration and reducer](App/Demo/ChatFeature.swift) · [Custom card call site](App/Demo/ChatView.swift)

Explore per-page queues, priority changes, and interrupted presentations in the [demo walkthrough](DEMO.md). Read about reducer ordering, lifecycle events, and testing in the [implementation guide](HANDOFF.md).
