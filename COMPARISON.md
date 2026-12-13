# One download library, two TCA APIs

Open **Feature-owned**, then **Notice center**. Both tabs share file controls and queue rules. Notice center also has a [timed tip](DEMO.md#swap-two-child-views) that replaces a child view in place. The stores are independent. The third tab, **Queue lab**, keeps the room examples for native sheets, alerts and editor lifecycles.

## Start with the same gesture

Tap **Fail download** on Field notes, then on Trail map. Tap **Show activity history**. Dismiss the first toast and tap **Retry** on the second. In each tab, only Trail map increments its retry count. The history card waits for both toasts and includes the retry.

| Where to look | Feature-owned | Notice center |
| --- | --- | --- |
| [Shared rules](App/LibraryDemo/WorkspaceNotice.swift) | A declaration maps a local value to a queue intent. | A dependency accepts the same intent directly. |
| Row reducer | [OwnedDownloadRow](App/FeatureOwnedDemo/OwnedWorkspaceFeature.swift) owns optional destinations and typed lifecycle actions. | [NoticeDownloadRow](App/NoticeDemo/NoticeWorkspaceFeature.swift) posts or awaits requests and reads its own inline slot. |
| SwiftUI | [OwnedDownloadView](App/FeatureOwnedDemo/OwnedDemoTab.swift) declares its inline and toast modifiers. | [NoticeDownloadView](App/NoticeDemo/NoticeDemoTab.swift) declares inline layout. [NoticeSlots](App/NoticeDemo/NoticeSlots.swift) supplies toasts, the history overlay and the sheet once per screen. |
| Screen | [OwnedScreenFeature](App/FeatureOwnedDemo/OwnedScreenFeature.swift) installs the queue and the child presentation declarations. | [NoticeScreenFeature](App/NoticeDemo/NoticeScreenFeature.swift) composes the queue with Scope and connects a visit-scoped client. |
| Leaving a workspace | The queue ends outstanding entries. Downloads cancels delayed effects. | The screen closes the inbox and resolves waiting calls. Delayed effects still hold the closed client. |

## Compare Retry

### Feature-owned

The row owns the value and declares how it maps to the shared policy. Each append gets a distinct turn. The modifier sends the button action back to that occurrence.

```swift
// State
@ObservationStateIgnored @QueuedPresentation var failure: String?

// Action
case failure(QueuedPresentationAction<FailureAction>)

// In static presentations
.toast(\.$failure, action: \.failure, intent: { state, _ in .downloadFailed(file: state.id) })

// In the reducer
case .failed:
    let title = WorkspaceNotice.downloadFailed(file: state.id).title
    state.$failure.append(title)
    return .send(.activity(title))

case let .failure(.presented(id, .retryTapped)):
    state.retries += 1
    state.$failure.remove(id)
    return .send(.activity("Retried \(state.id)"))

// On the row view
.toast(item: $store.scope(\.$failure, action: \.failure)) { title, send, dismiss in
    DownloadFailureToast(title: title, retry: { send(.retryTapped) }, dismiss: dismiss)
}
```

The parent downloads reducer records the row’s activity. The library owns the overlay and reads the latest history when the queue grants it.

### Notice center

The row captures the [client](App/NoticeDemo/NoticeClient.swift) when it starts its effect. The screen records activity. The workspace renders the standard toast. After the exit animation, Retry resumes exactly one call through [NoticeVisit](App/NoticeDemo/NoticeVisit.swift).

```swift
@Dependency(\.notices) var notices

// In the failure effect
if await notices.request(.downloadFailed(file: file)) == .retryTapped {
    await send(.retryTapped)
}

// In the row reducer
case .retryTapped:
    state.retries += 1
    return .none
```

The row has no toast property or modifier. The client also returns an end reason for dismissal, expiry or leaving. This row only acts on Retry.

## Compare an inline message

Tap **Check file** twice on one file and once on the other. Both rows can display a message. **Done** advances the selected file. Both implementations keep the view mounted while its value is nil.

| Row code | Feature-owned | Notice center |
| --- | --- | --- |
| State | `@ObservationStateIgnored @QueuedPresentation var message: Int?` | `@ObservationStateIgnored @NoticeSlot var message: WorkspaceNotice?` |
| Connect | `.inline(\.$message, action: \.message, intent: { state, number in .fileChecked(file: state.id, number: number) })` | `self._message = NoticeSlot(.inline(WorkspaceNotice.row(id)))` in the state initializer |
| Request | `state.$message.append(state.checks)` | `notices.post(.fileChecked(file: state.id, number: state.checks))` |
| Render | `.queuedInline(item: $store.scope(\.$message, action: \.message))` | `if let item = store.presented(\.$message)` in the row, with `.noticeSlot(store, \.$message)` on stable controls |
| Done | `item.dismiss()` | `item.send(.doneTapped)` |

Both versions send the same file and number to the scheduler. The feature-owned property also retains waiting entries and receives lifecycle actions. The reader exposes only the granted notice. The renderer reports appearance and gestures for the current turn. The queue checks those events and decides when to advance. A pending request never becomes visible through either optional value.

## Compare a toast or overlay followed by a sheet

Under **Queue examples**, tap **Toast then sheet** or **Overlay then sheet**. Both reducers request two turns immediately. The queue controls the transition. A normal sheet waits for every visible toast and the current modal to finish. A native sheet keeps its slot until SwiftUI calls `onDismiss`.

| Step | Feature-owned | Notice center |
| --- | --- | --- |
| Request the toast | `state.$toast.append(.beforeSheet)` | `notices.post(.exampleToast(.beforeSheet))` |
| Or request the overlay | `state.$historyTitle.request(WorkspaceNotice.activityHistory.title)` | `notices.post(.activityHistory)` |
| Request the sheet | The next reducer action calls `state.$sheet.append(.init(after: first))`. | `notices.post(.exampleSheet(after: first))` |
| Render and close | [The library](App/FeatureOwnedDemo/OwnedDemoTab.swift) scopes a child store. Done sends its `.done` action and the child invokes TCA’s dismiss dependency. | [The workspace](App/NoticeDemo/NoticeSlots.swift) binds the granted item to a native sheet. Done and swipe report interactions. `onDismiss` completes the exit. |

The two three-toast examples differ in placement. Each sends three requests. With `.top`, `.center` and `.bottom`, all three can appear together. With three requests for `.bottom`, each waits for the previous one to leave. The feature-owned modifier reads all occurrences from one property. The notice workspace reads one slot per position. Each toast reports when its own exit animation finishes.

[Shared example inputs](App/LibraryDemo/WorkspaceNotice.swift) · [Feature-owned reducer](App/FeatureOwnedDemo/OwnedWorkspaceFeature.swift) · [Notice center reducer](App/NoticeDemo/NoticeWorkspaceFeature.swift)

## Include the parent wiring in the comparison

Both trees have four levels below the screen. Each workspace owns its queue and clears it on leaving. The shared [workspace picker](App/LibraryDemo/LibraryWorkspaces.swift) sends the same enter and leave actions.

**Feature-owned** uses `.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)`. Each parent declares its immediate participating children with `.scope` or `.forEach`. These declarations also compose the child reducers. The screen installs `.queuedPresentationHost` directly.

**Notice center** uses `Scope(state: \.queue, action: \.queue) { Queue() }`. The screen supplies readers before initial child state is created, then injects the visit client into the workspace reducer. Intermediate parents use ordinary TCA composition. A child that renders a slot declares `@NoticeSlot`, conforms its action to `NoticeSlotAction` and forwards `case let .notice(event): notices.report(event)`. Its view uses its own store. The workspace handles floating components in `NoticeSlots`. The library, downloads section and file rows render their inline values independently. This tab uses no SwiftUI environment key, preference or presentation host.

**Where dismissal lives** matters when choosing an API. In Feature-owned, the child can dismiss an occurrence and react to its lifecycle. In Notice center, callers can request a presentation and await its outcome. The queue owns dismissal, timeouts, preemption and the interval before the next turn. Cancelling an awaiting effect detaches its listener. The accepted request remains eligible.

For a new standard failure toast, the dependency version needs only another caller. For a custom destination with its own reducer, lifecycle or view, the feature-owned version puts that work alongside the requesting feature. The [matched tests](Tests/LibraryComparisonTests.swift) exercise both implementations in mounted SwiftUI views.
