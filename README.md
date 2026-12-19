# Hailbell for iOS

In-app support chat and push notifications for iOS 16 and later. Customers write from a native chat screen inside your app; you answer from the [Hailbell](https://hailbell.com) dashboard, Discord or Telegram, and your reply reaches them live or as a push notification.

When the support AI hands a chat to your team while nobody is around, the chat shows a reply time card saying when to expect a reply, in the customer's own time, with a button to turn on notifications. The card arrived in 1.3.0; earlier versions show the same words as a normal message.

This package has two libraries:

- **Hailbell**: the chat screen, identity, signals and push. Add it to the app.
- **HailbellNotificationService**: images, buttons, badge increments and delivery receipts for Hailbell's push campaigns. Add it to a Notification Service Extension, never to the app.

## Install

In Xcode, choose **File > Add Package Dependencies...**, enter

```
https://github.com/vidursaini/hailbell-ios
```

and pick **Up to Next Major Version** from `1.2.0`. Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/vidursaini/hailbell-ios", from: "1.2.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [.product(name: "Hailbell", package: "hailbell-ios")]),
]
```

The repository is public, so Xcode Cloud and other CI fetch it with no extra access.

## Quick start

1. Create an app at [app.hailbell.com](https://app.hailbell.com) with platform iOS and your bundle ID. Copy its **App ID** (`app_...`). The App ID is public and belongs in your code.
2. Configure once at launch, then open the chat from a button:

```swift
import Hailbell

// application(_:didFinishLaunchingWithOptions:)
Hailbell.configure(appId: "app_XXXXXXXX")
Hailbell.setMetadata(["plan": "free"])     // shown beside the chat in the dashboard

// A "Chat with us" button
Hailbell.shared.open()                     // or place HailbellChatView() yourself
```

3. For replies as push notifications, add the Push Notifications capability and pass the token:

```swift
func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    Hailbell.setPushToken(token)           // sandbox or production is read from the build
}

@MainActor func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
    if Hailbell.push.handle(r) { return }                                     // campaign pushes, and pushes about a request
    Hailbell.handleNotification(r.notification.request.content.userInfo)     // chat replies
}
```

With those two lines a push about a request on the Requests board opens the board on that request (1.8.0, see [Requests](#requests)).

4. On sign-out call `Hailbell.reset()`. When a user deletes their account, call `try await Hailbell.deleteData()`.

When the AI hands a chat to you while nobody is around, the chat shows a reply time card instead of a plain message: "Bello is offline right now. Usually back by **11:30 PM tonight**, your time.", worked out on the phone in the customer's own time zone and clock format, with a "Notify me when Bello replies" button that turns on notifications. Turn it on or off in the dashboard's AI replies settings. Older SDK versions show the same words as a normal message.

The full guide, with entry points, signed-in users, offers, App Store privacy answers and a checklist, is at [hailbell.com/docs](https://hailbell.com/docs). AI coding agents can install the Hailbell skill from `https://hailbell.com/skills/hailbell/SKILL.md`.

## Hailbell

| API | Use |
| --- | --- |
| `Hailbell.configure(appId:baseURL:)` | Call once at launch, before anything else. |
| `Hailbell.shared.open()` | Presents the chat as a full-height sheet over the top-most view controller. With Requests on, it presents the screen the dashboard puts first. |
| `Hailbell.shared.open(.requests)`, `.open(.chat)` | 1.7.0. Opens one screen directly: the Requests board or the chat. |
| `HailbellRequestsView()` | 1.7.0. The Requests board as a SwiftUI view, for a tab or your own navigation stack. |
| `Hailbell.presentation` | 1.7.0. `.automatic` (default), `.sheet` or `.fullScreen`: how `open()` puts its screen up. |
| `HailbellChatView()` | The chat as a SwiftUI view, to place it yourself. |
| `Hailbell.shared.unreadCount` | `@Published` replies not yet read; use it for a badge. |
| `Hailbell.teamPhoto: UIImage?` | Deprecated: set the photo in the dashboard. A bundled photo shows only until the chat hears from Hailbell, and never once the dashboard signs replies as the team, turns photos off or sets a photo for this app. |
| `Hailbell.identify(userId:name:email:identityToken:)` | Who the user is. Only `identityToken`, an HS256 JWT signed with the app's identity secret, links the chat across devices. |
| `Hailbell.identify(name:email:firebaseIdToken:)` | For apps on Firebase Auth: pass `{ try await Auth.auth().currentUser?.getIDToken() }`. Hailbell verifies the token, uses the Firebase uid as the user id, and links the chat across devices without a backend of your own. Set the Firebase project in the dashboard's push settings. |
| `Hailbell.asksForNotifications` | Default true. After the first message, the chat offers to turn on notifications if they're off. Set false if your app asks itself. The reply time card's "Notify me" button shows either way, since the customer taps it. |
| `Hailbell.darkMode` | Set true for an always-dark app (or false for an always-light one) so Hailbell's screens match it. Default nil: from 1.9.0 the dashboard's chat design decides when it says Always light or Always dark, and otherwise the screen that opens Hailbell (see [Light or dark, gradient and haptics](#light-or-dark-gradient-and-haptics-190)). Before 1.9.0, nil followed the phone. |
| `Hailbell.setMetadata(_:)` | Context shown beside the chat, merged with what you sent before. `appVersion`, `os` and `locale` are sent automatically. Set `superwallUserId` or `revenueCatUserId` to match purchases. |
| `Hailbell.track(_:properties:)` | A signal shown beside the chat, such as `paywall_decline` or `chat_opened`. |
| `Hailbell.setPaywallPlacements(_:)` | The placements an offer can open. |
| `Hailbell.onPaywall` | `(placement, purchased) -> Void`: open the paywall, and call `purchased()` if they buy. |
| `Hailbell.setPushToken(_:sandbox:)` | The APNs token. The environment is read from the build's provisioning profile. |
| `Hailbell.handleNotification(_:) -> Bool` | Opens the chat for a tapped reply push (`userInfo["hailbell"]`). From 1.8.0 it also opens the Requests board on the request a push is about. It returns true for every push about a request, even when the app's board is off and nothing opens (the push then goes to `Hailbell.push.onOpen`). False for every other notification, campaign pushes included: those go to `Hailbell.push.handle`. |
| `Hailbell.setProfile(name:photoURL:)` | 1.10.0. The user's public name and picture, for a Requests board set to *Names and pictures from your app*. See [Usernames and profile pictures](#usernames-and-profile-pictures-1100). |
| `Hailbell.reset()` | On sign-out: clears the identity, the public profile and the cached chat. |
| `Hailbell.deleteData() async throws` | Deletes the user's chat, images and details from Hailbell. |
| `Hailbell.shakeToReport` | Default false. When true, shaking the phone opens the report screen. |
| `Hailbell.trackScreen(_:)` | Notes the screen the user is on. A bug report carries the last 10. |
| `Hailbell.reportBug()` | Opens the report screen, for a "Report a problem" button. |
| `Hailbell.log(_:)` | 1.2.0. Keeps a line for the next bug report. The last 50 stay in memory on the phone. |
| `Hailbell.logRequest(_:response:error:)` | 1.2.0. Call after a URLSession call; records it only if it failed (status 400 or more, or no answer). A bug report carries the last 10. |
| `Hailbell.logRequest(method:url:status:)` | 1.2.0. Records a failed request by hand. |

`Message`, `Attachment`, `Card` and `ReportDetails` are public, for apps that read the conversation.

## Requests

From 1.7.0 your app can have a Requests board: a public list where users post feature requests, upvote them and comment, and your team answers with a Team badge and moves each request through a status (In review, Planned, In progress, Completed). It is the same native SwiftUI as the chat, in the customer's language, with reporting and hiding built in.

You turn it on in the Hailbell dashboard, per app, and pick which screen opens first: the board (with a button to the chat), the chat (with a button to the board), or the board only. `Hailbell.shared.open()` follows that choice, so an app that already calls `open()` gets the board without a code change once it ships with 1.7.0. A chat-only app needs no change either: `open()` keeps presenting the chat as a sheet, exactly as before.

To open one screen whatever the dashboard puts first:

```swift
Hailbell.shared.open(.requests)   // the board
Hailbell.shared.open(.chat)       // the chat
```

If the dashboard has that screen off, the one that is on opens instead. With Requests on, `open()` covers the app and shows a close button, because the board has screens of its own to move between. Set `Hailbell.presentation = .sheet` (or `.fullScreen`) to always get one or the other.

To give the board a tab of its own, place `HailbellRequestsView()` inside your navigation stack. It pushes its screens there, so your tab bar stays in view:

```swift
TabView {
    NavigationStack { HailbellRequestsView() }
        .tabItem { Label("Requests", systemImage: "lightbulb") }
}
```

**Swipe back from the chat (next release).** The chat pushed from the Requests board hides the system navigation bar to draw its own header, which used to switch off the edge swipe back to the board. It now keeps it: swiping from the left edge goes back to the Requests list, inside your own `NavigationStack` too (`SwipeBack.swift`). It needs no code.

**Optional AI moderation.** When the session supplies a moderation provider and revision, the SDK asks before each public request, comment or reply. The alert names the provider and explains that only the post text (including the request title and any personal details the user types) would be shared. Choosing **Share text** sends the revision as `moderationConsent` on that submission only. **Manual review** submits without consent. **Cancel** keeps the draft and sends nothing. The SDK never remembers the choice. Sessions without moderation and private chats work as before.

**Post anonymously (1.9.0).** When the board shows first names, the new-request form has a *Post anonymously* switch for a user whose name Hailbell knows. It starts off, says "Shown as Emma" or "Your name won't be shown" under it, and the choice is remembered on the phone. Other users see no name on that request or on its author's own comments under it. Your team still sees who posted it, marked *Posted anonymously* in the dashboard. It needs no code.

### Usernames and profile pictures (1.10.0)

If people have a public name and a picture in your app, such as "Night Owl 42" with an avatar, the board can show those instead of a first name. Pick **Names and pictures from your app** under *Names on posts* in the board's settings in the dashboard, and tell Hailbell who the person is:

```swift
Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: "https://cdn.example.com/avatars/42.png"))
```

- **What to pass.** The name other users know them by (up to 40 characters) and the address of their picture. The picture must be a public `https` address of at most 500 characters; anything else counts as no picture. The phone loads it straight from that address, and Hailbell never fetches or stores it. Everyone on the board can see both, so pass only what is already public in your app.
- **When to call it.** Whenever you know them: before or after `identify`, at every launch, signed in or not. It is kept on the phone, and the same values again do nothing. `nil` clears that field, and `setProfile(name: nil, photoURL: nil)` removes the profile.
- **What shows.** A round picture before the name on their requests and comments, and "Shown as Night Owl 42" with the picture in the new-request form. Someone without a profile shows their first name (Emma), and a picture that fails to load leaves the name alone. A username made up only of your app's name and words like admin, support or team is not shown: that person shows their first name instead.
- **Post anonymously still works.** The switch in the new-request form hides both the name and the picture on that request and on its author's comments under it.
- **Two rules.** Call `Hailbell.reset()` at sign-out, and call `setProfile` after `identify` whenever the signed-in user changes. `reset()`, `deleteData()` and an `identify` for a different person forget the profile on the phone and send nothing, so what Hailbell holds changes only when you call `setProfile` with the next person's name and picture. If your app signs users in with a plain user id (no identity token or Firebase), Hailbell knows one person per install: when the user id changes and you set no profile for the new person, Hailbell takes the last person's name and picture off.

A request or comment keeps the name and picture it was posted with. Users on an older version of your app see first names and no pictures.

### Pushes about a request (1.8.0)

Hailbell sends a user a push when your team comments on their request or changes its status, when someone replies to their comment, and when a request they voted for is completed. You switch each kind on or off in the dashboard. The server sends them only to apps on SDK 1.8.0 or later.

Tapping one opens the board on that request. The notification code from the quick start is all it needs: `Hailbell.push.handle(response)` does it, and so does `Hailbell.handleNotification(userInfo)`. Calling both for one tap opens it once. Nothing is counted for these pushes, so the SDK reports no open and the service extension sends no receipt for them.

- **App closed.** The SDK waits for `configure` and for the session to start, then opens the request. If the session takes more than 4 seconds after `configure`, or the phone is offline, it opens on what it has saved and the request's screen offers a retry. A tap is kept for 60 seconds: if your app calls `configure` later than that (after its own sign-in screen, say), nothing opens.
- **App in the background or open.** The request opens over whatever is on screen, your own sheets included. If Hailbell's board or chat is already up, that screen moves to the request instead of a second one stacking on top. If a screen of yours is closing or opening at that moment, the SDK tries again three times, 0.3 seconds apart, and then gives up.
- **iPad with several windows.** With `Hailbell.push.handle(response)` the request opens in the window the notification was tapped in. `handle(userInfo:)` and `handleNotification` don't know the window and use the one in front.
- **Closing it.** Back goes to the board's list, and the close button there returns to your app.
- **The request is gone** (deleted, hidden or merged away). The board's list stays, with the line "This request is no longer available."
- **The board is off** for the app. The push is treated like any other Hailbell push: `Hailbell.push.onOpen` is called if you set it, and nothing else opens. `handle` and `handleNotification` still return true.
- **Sign-out.** A tap that was still waiting when the person changes opens nothing: `Hailbell.reset()` after someone was signed in, `identify` with another user, another Firebase user, or `deleteData()`. A `reset()` while nobody is signed in changes nobody, so the tap still opens.
- **In the foreground** iOS shows the banner only if your `userNotificationCenter(_:willPresent:)` returns `.banner`, as for chat replies.

`HailbellNotification.requestId` is the request's id (`req_…`) for these pushes and nil for every other push. `onOpen` is not called for a request push while the board is on, since Hailbell opens it itself.

## Light or dark, gradient and haptics (1.9.0)

None of this needs code: update the package, and the dashboard's chat design does the rest.

**Automatic appearance.** On iOS, chat, Requests and bug reports follow light and dark mode changes while open starting with SDK 1.11.1. Fixed choices still take priority. Hailbell uses `Hailbell.darkMode` when your code sets it, else the dashboard's **Chat design › Light and dark** when it says *Always light* or *Always dark*, else the look of the screen that opened Hailbell. Before 1.9.0 a full-screen Requests board in an always-dark app on a phone set to light opened dark and turned white a moment later. Two limits: the system's confirmation dialogs take the phone's look. On a fresh install with *Always light* or *Always dark* in the dashboard, the first open can change look once, when the first session answers.

**App background (1.12.0).** Native iOS and Android SDKs 1.12.0 let apps supply their own decorative background for chat and Requests. Set Hailbell.supportBackground before opening support. The callback receives the resolved dark-mode flag. Clear it to use the dashboard background again. Use a full-size view without controls and avoid capturing a screen or activity.

`Hailbell.supportBackground = { dark in AnyView(MyBackground(dark: dark)) }`

**Gradient background.** In the dashboard's **Chat design › Colors**, *Gradient to* (a second color) and *Gradient direction* under *Chat background* make the background a gradient, for light and for dark. The chat and every Requests screen paint it behind their content, bars included. Text colors follow light or dark mode, not the gradient, so keep both colors light in the light palette and dark in the dark one.

**Haptics.** The controls of the chat and Requests screens give a light tap, a vote that lands a firmer one, tabs and switches a tick, and a post that goes through or is refused the system's success or error pattern. The sort and More menus give no tap when they open.

## Photos and videos

The attach button in the chat picks up to four photos with the system photo picker. When Hailbell turns videos on for the app, the same picker also offers one video per message, usually a screen recording of the bug. The server says so in the chat session (`videos`, with the size and length limits); an older server, or attachments turned off in the dashboard, means photos only.

The SDK compresses a video on the phone before it uploads it, so a two-minute screen recording ends up at about 18 MB or less: H.264 at most 1280 pixels on the long side and 30 frames a second, AAC audio at 64 kbps, with the recording's rotation applied so a portrait recording stays portrait. A video over the length limit is refused before compressing, with a message that says the limit. The composer shows "Preparing video…" with its progress, and removing the video stops the work. A failed send keeps the compressed file, so tapping to retry doesn't compress or upload it again.

In the chat a video shows its first frame, a play button and its length, and a tap plays it full screen with sound. Hailbell keeps videos for 30 days. After that the message shows "Video no longer available". `Attachment.type` is `"video/mp4"` for a video, with `duration` in seconds and `expired` once the file is gone. All three are nil on older servers.

The picker runs outside the app, so no photo library usage description is needed.

## Bug reports

```swift
Hailbell.shakeToReport = true          // shake the phone to report a problem
Hailbell.trackScreen("Settings")       // call as screens appear
Hailbell.reportBug()                   // or open it from a "Report a problem" button
```

The report screen opens with a screenshot of what was on screen. The user can mark it up with a red pen, remove it, and say what went wrong. Send posts it with the app version and build, the device model, the iOS version, the locale and the last 10 screens from `trackScreen`.

It lands in the normal chat inbox as a message from that user, tagged as a bug report, and the dashboard's Bugs filter lists only reports. Replies go back to the chat like any other. There is no session replay: nothing is captured or sent until the user taps Send, and the screen names stay in memory until then.

### The app's log and failed requests (1.2.0)

```swift
Hailbell.log("Restore tapped")                                   // a line you want in the next report

do {
    let (data, response) = try await URLSession.shared.data(for: request)
    Hailbell.logRequest(request, response: response, error: nil) // kept only if it failed
} catch {
    Hailbell.logRequest(request, response: nil, error: error)    // no answer: offline, timed out
    throw error
}

Hailbell.logRequest(method: "POST", url: url, status: 422)       // or by hand
```

Both are opt-in. The SDK doesn't read the console or watch the network by itself. It keeps the last 50 log lines and the last 10 failed requests in memory, and sends them only with a bug report the user chooses to send. A failed request is one with status 400 or more, or no answer, and it keeps the method, address, status code and time, never bodies or headers. Before anything leaves the phone, addresses lose their query strings and secret-looking parts (emails, tokens, keys, long ids, JWTs, phone numbers) become `:redacted`, and passwords, tokens, API keys and Bearer values in log lines become `[redacted]`. Hailbell's server applies the same rules again.

The dashboard shows them under the report, next to the customer's plan and purchases. The customer's own chat doesn't show them.

### Asking for a report

A teammate can ask for a report from the dashboard (**Ask for bug report**), with `!bugreport` in Discord or Telegram, or with the **Ask for a bug report** button in Slack. The AI can add the same request to its reply when a customer describes a bug. In SDK 1.2.0 and later the message has a **Send a bug report** button that opens the report screen, where the user can also add a screenshot from their photos. Older SDKs show the message as text.

## Edited and deleted replies

Your team can edit or delete a reply after sending it (dashboard). The chat shows the new wording, with "Edited" under it when the customer had already read the old one, and "This message was deleted" in place of a deleted reply, in the customer's language. Both arrived in 1.4.0; earlier versions show the new wording without the label, and a deleted reply as that line in English. `Message.edited` and `Message.deleted` carry the two flags. Nothing to set up.

## Hailbell.push

Hailbell's own push notifications, sent from the dashboard, the REST API or an AI agent over MCP:

| API | Use |
| --- | --- |
| `requestPermission(provisional:) async -> Bool` | Asks, then registers with APNs. |
| `permission` | The current `UNAuthorizationStatus`. |
| `setTags(_:)` | Key/value data for segments and `{{tag.x}}`; `nil` removes a tag. |
| `setMarketing(_:)` / `optOut()` | Promotional opt-in, or stop all pushes to this device. The marketing choice is saved and sent with every subscribe, so a new token keeps it. New devices start opted out. |
| `handle(_ response:) -> Bool` | Opens a tapped Hailbell push's link, or hands it to `onOpen`. From 1.8.0 a push about a request opens the Requests board on that request instead. |
| `handle(userInfo:actionIdentifier:) -> Bool` | The same, from the payload, for push libraries that pass on `userInfo` rather than the response (React Native, Flutter). |
| `onOpen: ((HailbellNotification) -> Bool)?` | Route deep links yourself, and return true when handled. `HailbellNotification.requestId` (1.8.0) is set for a push about a request; Hailbell opens those itself while the board is on. |
| `clearBadge(appGroup:)` | Resets the badge kept by the service extension. |

## HailbellNotificationService

Add a Notification Service Extension target in Xcode, link **HailbellNotificationService** to it, and make its class:

```swift
import HailbellNotificationService
final class NotificationService: HailbellNotificationService {
    override var appGroup: String? { "group.com.example.app" }   // only for badge increments
}
```

It adds images and buttons, handles badge increments and sends delivery receipts (none for a push about a request, which Hailbell doesn't count). Other pushes pass through untouched. Set `HailbellAPI` in the extension's Info.plist to point at another server.

## Requirements

- iOS 16 or later, Swift 5.9 or later.
- On iOS 26 the composer and buttons use Liquid Glass; below that they use flat fills in the theme's colours.
- No third-party dependencies.
- Each library carries its own `PrivacyInfo.xcprivacy`, which Xcode merges into the app's privacy report.

## Files

| File | What it holds |
| --- | --- |
| `Hailbell.swift` | Public entry point, session and retry, sheet presentation |
| `Client.swift` | HTTP and WebSocket client, install id in the Keychain, public models |
| `ChatModel.swift` | Chat state: cache, paging, sending, uploads, ticks, typing, presence, cards |
| `ChatView.swift`, `MessageRow.swift`, `Composer.swift` | The chat UI: header, bubbles and cards, composer |
| `BugReport.swift` | Shake to report, the report screen and the screenshot markup |
| `ChatTheme.swift`, `Glass.swift` | Colours from the dashboard's Chat design, Liquid Glass on iOS 26 with fallbacks |
| `L10n.swift` | The chat's own words in 14 languages |
| `Push.swift` | `Hailbell.push` |
| `RequestPush.swift` | What a tapped push about a request opens, and when |
| `SwipeBack.swift` | Keeps the edge swipe back on screens that hide the navigation bar |
| `PrivacyInfo.xcprivacy` | The privacy manifest Xcode merges into the app's report |

## Support and license

Questions: hello@hailbell.com, or the chat on [hailbell.com](https://hailbell.com).

MIT. See [LICENSE](LICENSE).
