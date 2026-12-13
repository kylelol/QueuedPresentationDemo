# Queued presentation demo

**Feature-owned** and **Notice center** implement the same download library with independent stores. They share [the visual components](App/LibraryDemo/LibraryComponents.swift), [scheduling policy](App/LibraryDemo/WorkspaceNotice.swift) and queue reducer. **Queue lab** contains the original stream rooms, sheets, alerts, editor and mounting demos.

Open [QueuedPresentationDemo.xcodeproj](QueuedPresentationDemo.xcodeproj), select the **QueuedPresentationDemo** scheme and an iPhone simulator, then press **⌘R** to run or **⌘U** to test. The sample targets iOS 18 and uses TCA 1.26.2.

## Compare the two APIs

Run these steps first in **Feature-owned**, then in **Notice center**. Both follow the path **Screen → Workspace → Library → Downloads → Row**. Switching tabs ends the outgoing visit. The tabs have separate retry counts, check counters and activity histories.

[Compare the Swift code side by side](COMPARISON.md) · [Tests that mount both pages](Tests/LibraryComparisonTests.swift)

Tap **Check file** twice on Field notes, then once on Trail map. Both rows show **Check 1 complete**. The queue shows one waiting request. Tap **Done** on Field notes. Only that row advances to **Check 2 complete**. Switch to **Shared** and back. Both queues open empty, and you can check either file again.

### Try Queue examples in either library

Scroll below Downloads and start with an empty queue. The **Waiting** count shows pending requests only.

| Tap | Expected behavior |
| --- | --- |
| **Show 3 toasts at once** | Top, center and bottom appear together. Dismiss the center toast with × and the others keep their own timers. |
| **Queue 3 bottom toasts** | Toast 1 of 3 appears with two waiting. Each × or four-second timeout advances the queue. |
| **Toast then sheet** | The sheet appears in the waiting list while the bottom toast is visible. Dismiss the toast or wait for it to expire. |
| **Overlay then sheet** | Activity history appears first. Tap **Close history** to give the sheet its turn. |

Both sequences end with a native **Sequence complete** sheet. Tap **Done** or swipe down to close it. To see how the queue handles more work, start **Queue 3 bottom toasts** and tap **Toast then sheet** before they finish. The three numbered toasts keep their order.

[Compare the sheet APIs](COMPARISON.md#compare-a-toast-or-overlay-followed-by-a-sheet) · [Shared controls](App/LibraryDemo/LibraryExamples.swift)

### Try the other components

1. In **Personal**, tap **Fail download** on both files in quick succession. Each failure gets its own bottom toast. Tap **Retry** on the second toast. Only the second file’s retry count increases.
2. Tap **Go offline**, then **Request urgent update**. The same space under the library title now shows the higher-priority update. Tap **Got it** to reveal **Working offline** again. If you reconnect before tapping **Got it**, the offline message has already been withdrawn.
3. Fail a download and immediately tap **Show activity history**. The overlay waits for the toast to finish. The overlay reads this workspace’s download history, including which file was retried.
4. Tap **Fail in 3s** in Personal, switch to **Shared**, then return to Personal. The old failure cannot post into either workspace, even if you switch back before the three seconds are up. Existing retry counts and activity records belong to the workspace and survive the switch. Its queue opens empty.

## Inside Notice center

### Swap two child views

In **Notice center → Downloads**, tap **Queue download tip** twice. The normal hint changes to a tip, with one request waiting. Tap **Done**. The original hint returns and **Last tip** reads **Done tapped**. After a one-second pause the second tip appears. Leave it alone for five seconds. **Last tip** changes to **Timed out**. The requester learns how each turn ended without keeping an ID or running a timer.

[NoticeDownloadsView](App/NoticeDemo/NoticeDemoTab.swift) uses a normal SwiftUI branch inside the Downloads section.

```swift
if let tip = store.presented(\.$tip) {
    DownloadTip { tip.send(.doneTapped) }
        .onAppear { tip.appeared() }
        .id(tip.id)
} else {
    DownloadHint()
}
```

A stable section around both branches has `.noticeSlot(store, \.$tip)`. It tells the queue where a tip can appear, even when the hint is showing. Keep `.id` outside `.onAppear` so a replacement in the same branch reports its own appearance. Only the queue sets the visible value. The [intent](App/LibraryDemo/WorkspaceNotice.swift) sets the duration and the delay before the next turn in that slot.

### Follow an inline message from four levels down

The path is **Screen → Workspace → Library → Downloads → Row**. Each workspace has a queue and a single read-only projection for its renderers. The screen supplies that projection when constructing the child states. The [slot wrapper](App/NoticeDemo/NoticeClient.swift) uses a `SharedReader` to look up one location.

```swift
// NoticeDownloadRow.State
@ObservationStateIgnored @NoticeSlot var message: WorkspaceNotice?

init(id: String) {
    self.id = id
    self._message = NoticeSlot(.inline(WorkspaceNotice.row(id)))
}
```

1. The row attaches `.noticeSlot(store, \.$message)` to its controls. While that location is missing, the scheduler skips its requests. Other rows stay eligible.
2. On **Check file**, the row calls `notices.post(.fileChecked(file: state.id, number: state.checks))`. The screen submits the request to its queue.
3. When the queue grants the turn, `store.presented(\.$message)` provides the active value and callbacks for this turn. The row draws the result where it belongs in its layout.
4. **Done** calls `item.send(.doneTapped)`. The row's `.notice` action forwards the event to `notices.report`. The queue checks that this turn is current, has appeared and accepts Done. Stale callbacks cannot remove a replacement.
5. The queue advances that file and publishes the next value or nil. The same reader stays connected across visits.

The header uses the same pattern. **Go offline → Request urgent update → Got it** suspends and then restores the offline banner. Reconnecting while the update is visible clears the underlying condition. Each restored banner gets a fresh turn.

### Follow a Retry from four levels down

The path is **Screen → Workspace → Library → Downloads → Row**. Each level uses ordinary TCA composition. The row captures the client for the current visit when the failure effect starts.

```swift
// NoticeDownloadRow
if await notices.request(.downloadFailed(file: file)) == .retryTapped {
    await send(.retryTapped)
}
```

The client gives each call a fresh ID internally. The screen composes the queue like any other TCA child.

```swift
Scope(state: \.queue, action: \.queue) { Queue() }
```

The workspace reads `store.presented(\.$bottom)` and draws the toast. Tapping **Retry** sends `.retryTapped` to the queue. The queue removes the visible grant, and holds the position until the animation reports `exitCompleted()`. The terminal delegate carries the request ID, end reason and accepted response. The visit resumes the matching caller exactly once. Other rows keep waiting.

**Close**, a swipe and timeout use the same queue decisions. A native sheet finishes at `onDismiss`. A caller that cancels its effect stops listening while its accepted request stays in the queue. Use `notices.post` for a one-way request or `await notices.request` to receive an outcome.

The two calls use different admission rules. A one-way post follows `WorkspaceNotice.coalesces`, so two requests for activity history share one card. Repeated toasts keep separate turns. A call that awaits a result always gets its own ID and reply. If you cancel the listener, its toast still runs through the queue and any later Retry has no caller to resume. Keep the effect alive when a button needs the original feature to act.

| Responsibility | Source |
| --- | --- |
| Child composition, request, and local Retry action | [NoticeWorkspaceFeature.swift](App/NoticeDemo/NoticeWorkspaceFeature.swift) |
| Notice inputs, slot choice, and priority | [WorkspaceNotice.swift](App/LibraryDemo/WorkspaceNotice.swift) |
| Request and reader dependency | [NoticeClient.swift](App/NoticeDemo/NoticeClient.swift) |
| Visit-scoped inbox, cancellation, and per-request replies | [NoticeVisit.swift](App/NoticeDemo/NoticeVisit.swift) |
| Inject the dependency, consume requests, and resolve responses | [NoticeScreenFeature.swift](App/NoticeDemo/NoticeScreenFeature.swift) |
| Read inline messages from the row and library stores | [NoticeDemoTab.swift](App/NoticeDemo/NoticeDemoTab.swift) |
| Register a location and report a gesture for the current turn | [PresentedNotice.swift](App/NoticeDemo/PresentedNotice.swift) |
| Validate events, run timers and finish exits | [PresentationQueueSlots.swift](App/QueuedPresentation/Queue/PresentationQueueSlots.swift) |
| Render standard toasts, overlays and sheets | [NoticeSlots.swift](App/NoticeDemo/NoticeSlots.swift) |
| Verify local responses, queue ordering, and leaving a workspace | [NoticeDemoTests.swift](Tests/NoticeDemo/NoticeDemoTests.swift) |

## Queue lab

Open **Queue lab** for the remaining walkthroughs. It uses the feature-owned API with the original Room A and Room B examples.

| Layer | What to look for |
| --- | --- |
| [Core](App/QueuedPresentation/Core) | The app-local `@QueuedPresentation` property wrapper, its projected request entries, `QueuedPresentationAction` and the reducer declarations that connect a child to its queue. |
| [Queue](App/QueuedPresentation/Queue) | The generic TCA queue, the intent policy it accepts, scheduling, timers, diagnostics and the screen’s `.presentationQueue` reducer modifier. |
| [SwiftUI](App/QueuedPresentation/SwiftUI) | The screen host and the child modifiers for inline content, sheets, native alerts, toasts and custom overlay alerts. |
| [Demo integration](App/Demo/Presentation) | The stream’s intent policy and typed alert responses. |

All four folders compile into the app target. For an end-to-end trace and a checklist for wiring a new feature, see the [handoff](HANDOFF.md).

## Try the inline room header

At the top of Room A, tap **Go offline**, then **Show urgent mention**. The header changes from **You’re offline** to **You were mentioned**. **Mark read** acknowledges that mention in the header feature and restores the offline message. Repeat **Show urgent mention**, tap **Reconnect** while the mention is showing, then **Mark read**. The room title stays in place and the message area clears. [Header controls](App/Demo/RoomHeaderView.swift) · [Requests and button action](App/Demo/RoomHeaderFeature.swift)

## Try the examples

Each room starts idle. Under **Try toasts**, tap **Queue top toast** twice, then **Queue bottom toast**. The first top and bottom toasts can appear together. Top toast 2 waits for the first top toast to finish. Tap **×** on a toast to advance its edge early. **This room’s queue** shows both active titles and the waiting requests. [Screen](App/Demo/StreamScreen.swift) · [Queue readout](App/Demo/QueueReadout.swift)

| In the room, tap… | What to watch |
| --- | --- |
| **Queue three bottom toasts** | Three bottom toasts appear in order. Tap **×** to advance early. A second batch adds three more turns. |
| **Show both edges** | A top toast and a bottom toast appear together. Each display timer starts on appearance. |
| **Interrupt toasts with a sheet** | Two toasts appear. After 1.5 seconds the player requests an urgent sheet, which interrupts both. **Recent events** shows the cancellations and sheet grant. |
| **Request unmounted sheet and queue 3 toasts** | The editor has a request ID while its draft is `nil`. Toasts can proceed. Tap **Mount child view** during the first toast to let the sheet take its next eligible turn. Alternatively, tap **Withdraw without mounting** or leave it waiting for 60 seconds to see expiry. |
| **Queue an alert, then a sheet** | Completing the native alert releases the modal slot for the player sheet. |
| **Queue overlay alert** | A custom overlay offers **Later** and **Mark all as read**. Later preserves the unread count. Mark all as read sends a typed action to Chat and clears the count. |

Each toast slides and fades from its edge, or fades in place with Reduce Motion. The child can supply any badge view. The overlay likewise supplies its card, two actions and accessibility labels. [Channel requests](App/Demo/Channel/ChannelFeature.swift) · [Toast modifiers](App/Demo/Channel/ChannelView.swift) · [Unmounted child](App/Demo/Editor/UnmountedChildDemo.swift) · [Unread card](App/Demo/UnreadMessagesCard.swift)

Each child view uses `@Bindable var store` and scopes the presentation it owns. Chat’s three modifiers show the native alert, the custom unread card, and a top toast:

```swift
.alert($store.scope(\.$alert, action: \.alert))
.overlayAlert(item: $store.scope(\.$unreadPrompt, action: \.unreadPrompt)) { prompt, respond, dismiss in
    UnreadMessagesCard(unreadCount: prompt.count, markAllRead: { respond(.markAllRead) }, later: dismiss)
}
.toast(item: $store.scope(\.$toast, action: \.toast)) { notice, _ in
    DefaultToastBadge(message: notice.message)
}
```

Actionable alert and overlay declarations require a typed `response:` route. A dismissal-only notice uses `QueuedPresentationAction<Never>` and omits the route. [Chat view](App/Demo/ChatView.swift) · [Chat reducer](App/Demo/ChatFeature.swift)

## See a request before it appears

Player asks for one sheet. The wrapper supplies a fresh ID to the builder when the property has no outstanding request.

```swift
state.$details.request { id in PlayerDetailsFeature.State(id: id) }
```

A second tap while the sheet is waiting or visible preserves the original request. Channel uses `.append` when every toast should take its own turn. [Player reducer](App/Demo/PlayerFeature.swift) · [Channel reducer](App/Demo/Channel/ChannelFeature.swift)

Tap **Queue player sheet** and tap **Disconnect chat**. The sheet shows **Chat alert request · Requested** and **Chat alert destination · None**. Chat has already supplied its alert and buttons. `chat.alert` stays `nil` until the queue grants it. Tap **Close player details**, then **Retry** on the alert. **Retry actions received** increments in Chat. Repeat with **Reconnect chat** before closing the sheet to withdraw a waiting alert. [Chat reducer](App/Demo/ChatFeature.swift) · [Sheet readout](App/Demo/PlayerDetailsView.swift)

Try **Queue channel toast** from the same sheet. The request is visible in the readout and the toast destination stays empty. After the sheet closes, the toast appears on the bottom edge. Or tap **Schedule background sync** and keep the sheet open for six seconds. The sync completion requests a top toast through Chat’s reducer, four scopes below the room. [Chat view](App/Demo/ChatView.swift) · [Stream composition](App/Demo/StreamFeature.swift)

## Edit two drafts

Tap **Queue both editors**. Enter a note in Editor A and tap **Save**. Editor B gets the next turn. Enter another note there and tap **Cancel** or swipe down. A’s saved text persists in memory, B’s previous text is preserved, and A’s save acknowledgement requests its own toast. To remove a waiting owner, open **Player details → Queue both editors → Remove Editor B** before closing player details.

Each row declares `@Bindable var store: StoreOf<EditorFeature>` and scopes the sheet from that store. The sheet receives a scoped draft store after grant and can send ordinary draft actions such as `.textChanged("Hello")` and `.saveTapped`.

```swift
.sheet(item: $store.scope(\.$draft, action: \.draft)) { draftStore in
    EditorSheet(store: draftStore)
}
```

[Editor row](App/Demo/Editor/EditorRow.swift) · [Editor reducer](App/Demo/Editor/EditorFeature.swift) · [Sheet contents](App/Demo/Editor/EditorSheet.swift)

Editor declares its two presentations once. Its ordinary TCA reducer requests a draft on edit and appends a toast after a successful save.

```swift
// EditorFeature
static var presentations: StreamPresentations<Self> {
    .init(
        .toast(\.$saveToast, action: \.saveToast, intent: { _, message in .activity(message) }),
        .sheet(\.$draft, action: \.draft, intent: { editor, _ in .edit(editor.owner) }) {
            EditorDraftFeature()
        }
    )
}
```

The editor conforms to `QueuedPresentationProviding`, so its declarations take effect in an ordinary reducer body and in a standalone `TestStore`. The draft handles Cancel with TCA’s `@Dependency(\.dismiss)`. Chat uses `state.$alert.cancelAll()` when the connection recovers. The room applies `.presentationQueue(\.queue, action: \.queue, presentations: Self.presentations)` to its reducer. Its declarations include the editor collection once.

```swift
.forEach(\.editors, action: \.editors) { EditorFeature() }
```

For a stored child, use `.scope(state:action:)` in the parent’s declarations. Both adapters compose the child reducer and carry its presentation routes to the room. Adding another destination to Editor or Chat takes a local declaration and view modifier. The existing parent entry carries it. [Stream composition](App/Demo/StreamFeature.swift) · [Chat declarations](App/Demo/ChatFeature.swift)

## Switch rooms and inspect a request

Queue three toasts in Room A. Switch to B while the first toast is visible, then return to A. Leaving A clears its grants, waiting entries, timers and queue history. To see a request arrive offscreen, tap **Schedule sheet in 5 seconds** in A, switch to B and return after five seconds. A starts its next visit with an empty queue. Domain data such as saved text and unread counts persists. [Room lifecycle](App/Demo/StreamPagesFeature.swift) · [Independent hosts](App/Demo/StreamPagesScreen.swift)

In **This room’s queue → Recent events**, **Request site** identifies the reducer line that requested or updated the occurrence. **Presenter Attached** adds the **Modifier site** from the child view. **Show both edges** and **Player details → Queue channel toast** both request the pinned-message toast through Channel, so its request and modifier locations match. The Xcode console logs the same locations under the `Queue` category. [Diagnostics tests](Tests/PresentationSourceTests.swift)
