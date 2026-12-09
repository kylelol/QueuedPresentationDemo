# Queued presentation demo

This standalone SwiftUI and Composable Architecture (TCA) sample gives each room its own presentation queue. A child requests a sheet, alert, overlay or toast by setting its own presentation state. It can do that from a button action or a background effect. A bridge registers that state with the room’s queue. The child view declares the content with a local modifier such as `.queuedSheet(item:)`. The queue decides when to show it, and the child reducer handles the interaction.

Open [QueuedPresentationDemo.xcodeproj](QueuedPresentationDemo.xcodeproj), select the **QueuedPresentationDemo** scheme and an iPhone simulator, then press **⌘R** to run or **⌘U** to test. The project targets iOS 18 and pins TCA 1.26.2. Xcode may need network access to fetch the packages on the first build. The demo itself runs offline.

For the design decisions, exact scheduling rules and how to add your own presentation, read the [agent handoff](HANDOFF.md).

## Try a child that never mounts

In either room, tap **Request unmounted sheet and queue 3 toasts**. The new editor owns a draft immediately, but its row has never entered the view tree. **Sheet request** shows **Waiting for child view**. The three channel toasts have a presenter and can appear in order while the sheet waits.

- Tap **Mount child view** while the first toast is visible. The sheet becomes **Eligible** at its original place, ahead of the later toasts. Once the visible toasts finish, its status becomes **Granted** and the editor opens. Tap **Cancel** to see the remaining toasts continue.
- Run it again and tap **Withdraw without mounting**. The editor clears its draft and the queue removes the waiting sheet. The toasts keep their order.
- Run it once more and leave the editor unmounted. The toasts can finish, and **Sheet request** becomes **Expired** 60 seconds after the original request. A new run creates a fresh editor and draft ID.

The demo uses the ordinary editor reducer, editor row and room queue. [Demo controls](App/Demo/Editor/UnmountedChildDemo.swift) · [Reducer tests](Tests/StreamPresentationTests.swift)

## See child-owned state while it waits

Open **Player details** and tap **Disconnect chat**. In the sheet, **Chat alert state** changes to **Set** and **Waiting requests** increases. Chat already owns a complete `@Presents var alert: AlertState<AlertAction>?` with its title, buttons and message. Tap **Reconnect chat** to see that state return to **Empty** and the request leave the queue. Disconnect again and tap **Close player details**. This time the waiting alert appears. Tap **Retry** and check **Retry actions received** in Chat. [Chat state and Retry handler](App/Demo/ChatFeature.swift) · [State and queue readouts](App/Demo/PlayerDetailsView.swift)

## Toast interruption and sequencing

Tap **Run toasts → sheet demo**. A top toast and a bottom toast slide into view. After 1.5 seconds the player requests attention, both toasts exit and the player sheet opens. Close it and scroll to **Presentation queue → Recent events**. Look for two cancellations followed by the sheet grant. To see ordinary FIFO behavior, tap **Queue three toasts** and dismiss the first with **×** or wait for its timer. The second and third appear in submission order.

## A custom alert with a feature action

In **Chat**, tap **Receive 3 messages**. Chat increments its unread count and requests a presentation. The queue grants a custom card drawn with SwiftUI’s `.overlay`. Tap **Later** to keep the three messages unread. Receive three more, then tap **Mark all as read**. The card closes and the counter in that room drops from six to zero.

Chat declares the card beside its native alert and status toast. **Mark all as read** calls `respond(.markAllRead)`. The modifier attaches the grant ID, the queue validates the tap, and Chat handles `.unreadPrompt(.presented(.markAllRead))`. **Later** calls the modifier’s dismissal closure. [Chat view](App/Demo/ChatView.swift) · [Card](App/Demo/UnreadMessagesCard.swift) · [Chat reducer](App/Demo/ChatFeature.swift)

## Two independent rooms

Swipe horizontally or use the Room A / Room B selector. Both pages run the same `StreamFeature`. Each owns a queue, chat and editors. A TCA identified collection keeps those states alive across swipes and routes child actions by the stable room ID. Each page applies `.queuedPresentationHost` to its own screen, passing its scoped queue and selection flag. Only the selected page mounts presenters, even if SwiftUI preloads both pages. [Page hosts](App/Demo/StreamPagesScreen.swift)

Tap **Queue three toasts** in Room A, then switch to Room B while the first toast is visible. Return to A. The toast, the two waiting requests and the previous visit’s **Recent events** have all been cleared. A mounted native sheet or alert finishes dismissing before the page switch takes effect.

To try a background event, tap **Schedule sheet in 5 seconds** in A, switch to B, and stay there until the five seconds have passed. Return to A. The player sheet request arrived while A was offscreen and was discarded. Feature data such as saved editor text, unread counts and sync counts persists across visits. [Page lifecycle and tests](Tests/StreamPagesTests.swift)

## Two independent editors

Tap **Queue both editors**, enter a note in **Editor A**, and tap **Save**. **Editor B** already holds the next place in line. Enter a different note in B and tap **Cancel** or swipe down. The stream shows A’s saved text and an **Editor A saved** toast. B retains its previous value. Tap either editor row to open it on its own.

Each editor owns an identified `@Presents var draft`. Its row passes a binding to the scoped draft store into the modifier:

```swift
.queuedSheet(item: $store.scope(\.draft, action: \.draft)) { draftStore in
    EditorSheet(store: draftStore)
}
```

The host matches the draft’s UUID to the queue grant. Typing, Save and Cancel send draft actions through the scoped store. Swiping down freezes the draft until the native sheet finishes dismissing. The adapter clears the binding only if it still points to that draft. [Editor row](App/Demo/Editor/EditorExamplesView.swift) · [Editor reducer](App/Demo/Editor/EditorFeature.swift) · [Sheet adapter](App/Adapters/QueuedSheet.swift)

Save requests dismissal immediately. A simulated async acknowledgement commits the note in memory and requests a toast. The queue holds the sheet slot through the native animation. With both editors queued, B keeps its earlier position ahead of the toast.

To remove a waiting owner, open **Player details → Queue both editors → Remove Editor B**. Closing player details now grants only A. Starting the two-editor demo again recreates B with a fresh identity.

## Follow a request

1. On a room’s first visit, the stream starts a simulated chat sync. Six seconds later the client sends `.syncCompleted` to Chat, four reducer scopes below the stream.
2. Chat increments its sync count and sets its `@Presents var toast` if the status toast is empty. Its `ownedPresentations` registers that notice’s ID with the `.chatSynced` intent.
3. `StreamPresentationBridge` compares registered destinations before and after the action. It submits the new ID to the room’s queue. The policy maps `.chatSynced` to a normal-priority top toast. An active sheet keeps the toast waiting.
4. ChatView declares `.queuedToast(item: store.toast)`. A SwiftUI preference carries the matching ID and content up to this room’s host. The host reports available IDs to the queue. Once the queue grants this ID, the host renders the badge. Appearance starts its four-second clock. When it ends, the bridge returns the grant ID to Chat so it can clear the matching state. [Chat view](App/Demo/ChatView.swift) · [Bridge](App/Demo/StreamPresentationBridge.swift) · [Host](App/Adapters/QueuedPresentationHost.swift)

Open **Player details** within six seconds of launching. Leave the sheet open and watch **Completed syncs** and **Waiting requests** increase. Close the sheet to see **Chat is up to date**. To repeat, tap **Schedule background sync** inside the sheet and leave it open. The button starts the simulated job. Its completion produces the request.

The same reducer path works with no SwiftUI views mounted. Each room starts its simulated sync on the first visit. The effect belongs to the room reducer and can complete after a swipe.

## Find the request and its presenter

Open **Presentation queue → Recent events**. **Request site** is the file and line of the destination’s `OwnedPresentation` registration in its owning feature. When a SwiftUI presenter attaches to that grant, the **Presenter Attached** entry also shows **Modifier site**, the file and line of the child view’s `.queuedSheet`, `.queuedAlert`, `.queuedToast`, `.queuedToasts` or `.queuedOverlayAlert`. The Xcode console includes the same details in the `Queue` category.

Try **Show channel toast** in the room, then **Queue channel toast** inside player details. Both controls send the same channel action. Both traces point to the channel’s toast registration in `StreamFeature.swift` and the `.queuedToast` declaration on `ChannelView` in `StreamScreen.swift`. For the second toast, the presenter entry appears after the sheet closes. A background sync shows its own request site in `ChatFeature.swift`. Controls use ordinary SwiftUI buttons throughout.

## Where decisions live

| Component | Responsibility |
| --- | --- |
| Chat, channel, player and editor reducers | Define the destination and its local interactions. Chat can withdraw its reconnect prompt. An editor handles typing, Save, Cancel and save completion. |
| Stream bridge and reducer | Observe added, changed and removed destinations. Submit or withdraw them from this room’s queue. Return lifecycle events and accepted button actions to the matching child. The stream’s `.demo` actions generate example inputs. |
| Presentation queue | Choose the presentation kind, edge, priority, coalescing, interruption, expiry and next grant. Keep each native modal's slot until dismissal finishes. |
| Child view modifiers | Declare which content to render for each destination and connect buttons to typed actions. |
| Room host and adapters | Report the IDs of child declarations to the queue. Match grants by ID, render at screen level and report appearance, dismissal and button taps. |

The queue's policy maps chat reconnect to a high-priority alert, ordinary player details to a waiting sheet, and urgent player attention to a sheet that can cancel active toasts. If a regular player sheet is already waiting, an urgent event upgrades that request. Status notices coalesce, while every activity message gets its own turn. Among requests with a declared presenter, equal priorities use FIFO. Promoting a waiting request keeps its ID, original arrival position and expiry deadline. A ready toast may use the opposite edge while one edge is busy. A ready modal waiting for the visible toasts to finish blocks later equal-priority toasts. A request still pending 60 seconds after submission expires.

## Try the other flows

- **Queue three toasts** submits Draft saved, Attachment uploaded and Message sent together. Tap again to append three more. Channel stores these occurrences in an identified collection, so even identical messages each get a turn. Tap the custom **×** to advance early.
- **Show both toasts** displays chat's top badge and the channel's bottom badge concurrently.
- **Interrupt toasts with sheet** sends the player’s `.attentionRequired` action. From idle, the sheet opens immediately. Tap **Show both toasts** first to see that same request cancel the visible toasts. The queue assigns urgency from the `.playerNeedsAttention` intent.
- **Run toasts → sheet demo** generates two status events and, 1.5 seconds later, the same `.attentionRequired` action. This lets you replay the sequence in one tap.
- **Run alert → sheet** submits both requests. Retry or Later closes the alert and the sheet gets its turn. Retry increments chat's counter once.
- Inside **Player details**, disconnect chat, then reconnect before closing the sheet. The reconnect event withdraws the waiting alert.

## Declare custom views in the feature

Here is the activity toast declaration in the channel view. The channel’s identified collection supplies the content. The modifier supplies a dismissal closure for that specific notice.

```swift
.queuedToasts(items: store.activities) { notice, dismiss in
    ActivityToast(message: notice.message, dismiss: dismiss)
}
```

Replace the badge with any SwiftUI view. The scheduler still controls order and placement. The shared toast adapter slides and fades each badge from its edge, or fades it in place with Reduce Motion. Player declares its details sheet locally, and each editor row supplies its draft store to the sheet. [Channel toast](App/Demo/StreamScreen.swift) · [Player sheet](App/Demo/PlayerView.swift) · [Editor rows](App/Demo/Editor/EditorExamplesView.swift)

In the selected room, a child can enqueue a destination before its view exists. The request stays pending until that destination’s ID appears in the host’s declaration set. Other ready requests can proceed. For a banner that should appear even when a particular row is off-screen, attach its declaration to a feature container that stays mounted. [Host and preference key](App/Adapters/QueuedPresentationHost.swift) · [Mounting tests](Tests/MountedPresenterTests.swift)

## Verification

Run **Product → Test** in the **QueuedPresentationDemo** scheme. The [test map in the handoff](HANDOFF.md#where-to-verify-a-change) links the reducer, queue, room-isolation and mounted-presenter suites. To check the animations on a simulator, run **Show both toasts** and **Run toasts → sheet demo** with Reduce Motion on and off.
