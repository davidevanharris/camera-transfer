# Apple Watch app

A small companion for Photo Super App. It shows what the iPhone app is doing, lets you pause, resume or
end an import, and lists camera batteries. It never uses the network: it talks only to its own iPhone app
over WatchConnectivity, a local link between the two devices.

Why it exists: the Live Activity on the Smart Stack showed a percent that did not move during an import.
The watch app is judged by one rule: **it never shows a number as current when it is not.**

## What you see on the wrist

Pages, moved with the Digital Crown (watchOS 10):

1. **Status.** A large ring with the percent in it, the state ("Importing", "Paused", "Needs you",
   "Finished"), where it comes from ("From OM-3"), "1,204 of 2,000", "About 12 min left", and "3 items
   couldn't be imported" when some failed. With nothing running: **Nothing running. Start an import on your
   iPhone.** Before the iPhone has ever connected: "Not connected yet. Open Photo Super App on your iPhone."
2. **Jobs.** Only when more than one thing runs: one row each.
3. **Controls.** Pause or Resume, **End import** (asks first: "End this import? 412 photos stay in Photos.
   The other 320 stay on OM-3 and are not imported."), and **Press shutter** when a camera remote is
   connected. It says what the watch cannot do: starting an import, choosing photos, culling and deleting
   are on the iPhone.
4. **Camera batteries.** "OM-3 80% · Connected", or "A7CR 2/3 · Last seen 2 h ago".

When an import finishes or needs you, the watch plays a haptic (success for a clean finish, a notification
tap for everything else) and the Status page shows the outcome for ten minutes. Always-On and Dynamic Type
are respected, every element has a VoiceOver label that reads the whole line.

## Honesty about old data

Everything on the watch is judged by the age of the snapshot (`sentAt`, set by the iPhone).

| Age of a running job | The watch shows |
| --- | --- |
| under 15 s | normal, with time left |
| 15 to 60 s | dimmed, "Updated 20 s ago", the time left is hidden |
| 60 s or more | "Not updating", the last percent dimmed and "Updated 1 min ago", and one sentence: "Open Photo Super App on your iPhone to keep it going." (or "The app on your iPhone is in the background, so updates stopped. Open it to keep going." when the iPhone said it went to the background) |

A paused or finished job does not change, so it is never "not updating"; its age is shown once it is 15 s
old. Outcomes leave the screen ten minutes after they were sent. Percent is rounded down and never "100%"
before the job says it is done. A job with no measure shows a spinner, never an invented number. The
percent and the wording are one function (`WatchWording`), unit tested.

## What was weighed

| Idea | Decision | Why |
| --- | --- | --- |
| Live import status | **Built** | The point of the app. |
| Speed | Left out | The phone has no reliable MB/s figure, and a speed on a wrist is noise. Time left is shown instead. |
| Cull and Best Photos progress | **Built** (read-only) | Same data path as imports: the activity list already carries it. No controls: analysis is not paused from the activity pill either. |
| Pause, Resume, End import | **Built** | The same functions the pill's buttons call. End import asks first. |
| Camera batteries | **Built** | The phone's `CameraBatteryStore` already has them, with their age. |
| Haptic and result screen | **Built** | While the watch app is on screen or wakes for the message. |
| Notification when the watch app is not running | Later | Needs a watchOS background task and local notification permission; the iPhone's own notifications already mirror to the watch. |
| Remote shutter | **Built**, only when ready | `DJIRemoteController.pressShutter()` is a clean command path (it is documented for a future watch). The button appears only while the remote is connected. In video mode it starts or stops recording, as the camera's own button does. Ricoh and Sony have no remote path in the app. |
| Complication / Smart Stack widget | Later (designed) | A watch widget is a second target with its own App ID and profile, and it can only read data through an App Group, which is a new capability for the signing setup. Nothing can push data to it directly. Design: the watch app writes the last snapshot into the group, the widget draws percent and state from it and always prints "Updated 3 min ago" next to a number older than a minute. Until then the iPhone's Live Activity still appears in the Smart Stack. |
| Starting an import, culling decisions, deleting | Never on the watch | Too much to get wrong on a wrist; the iPhone has the screens. |

## How data travels

| What | How | How often |
| --- | --- | --- |
| Latest state (jobs, batteries, flags) | `updateApplicationContext` (the system keeps only the newest and delivers it when the watch app runs) | At once for any change of state, control, failure count, battery or flag; at least every 5 s while a job should be reporting; and when progress moved by 1 %, at most once a second |
| Fast progress | `sendMessage`, only while the watch app is reachable | At most once a second, only for visible progress (0.1 %) or a 5 s heartbeat while running, so "Updated just now" stays true |
| Controls | `sendMessage` with a reply | Once per tap. Never queued: an old "end import" must not arrive an hour late. The iPhone refuses a command older than 30 s, for a job that is gone, or that the pill would not offer |
| Events that must arrive (finished, needs you, stopped) | `transferUserInfo` | Once per event; at most five waiting |

The iPhone side is `WatchLink` (`CameraTransfer/Core/Watch/`). It only reads `ActivityCenter` (the list the
activity pill and Live Activity already use), the importer's counts and `CameraBatteryStore`; it changes no
model and cannot delay an import. Every `WCSession` call runs on its own queue. It does nothing on iPad, in
unit tests, in screenshot mode, or when no watch with the app is paired. A finished import leaves the
activity list at once, so its outcome comes from the import history and is kept for ten minutes.

## When iOS suspends the iPhone app

Nothing can be sent. The iPhone app tells the watch when it goes to the background (one last snapshot with
`phoneInBackground`), and the watch notices silence by itself: after 60 s a running job turns into "Not
updating" as above. The import itself may carry on or be paused by iOS; the watch cannot tell, and says so.
Controls are greyed out while the iPhone is not reachable, with "Your iPhone isn't reachable. Open Photo
Super App on it, then try again."

## Files

- `WatchShared/` (compiled into the iPhone app and the watch app; Foundation only): `WatchStatus` (the
  snapshot, decoded leniently so an older watch app never fails on a newer phone app), `WatchWording`
  (words, staleness, presentation), `WatchWire` (wire format, commands, events, the send policy).
- `CameraTransfer/Core/Watch/`: `WatchSnapshotBuilder` (pure) and `WatchLink` (WatchConnectivity).
  One line in `ShellRoot.swift` starts it.
- `CameraTransferWatch/`: the watchOS app (SwiftUI, watchOS 10, single target).
- `CameraTransferTests/WatchSharedTests.swift`: encoding, old payloads, wording, staleness, the throttle,
  command mapping, events, the builder, and checks that the shared folder is Foundation-only and the watch
  app imports only SwiftUI, Foundation, Observation, WatchKit and WatchConnectivity.

The offline tests scan every top-level folder that contains Swift files, so `WatchShared/` and
`CameraTransferWatch/` are covered by `OfflineGuaranteeExtraTests` without any change to it.

## Turning it on

The watch target exists in the project and builds on its own (scheme `CameraTransferWatch`, watchOS SDK),
but it is **not linked into the iPhone app** in the committed project. That keeps the iPhone build, the
tests and the TestFlight upload exactly as they were until signing for the watch exists.
`python3 scripts/watch_embed.py on` adds the link (a target dependency and an "Embed Watch Content" copy
phase), `off` removes it, `status` says which. The CI builds from the checked-in `.xcodeproj`;
`project.yml` is only the fallback for regenerating it, so both are kept in step by hand.

Signing needs, once, for the bundle ID `com.davidharris.CameraTransfer.watchkitapp`: an App ID (no
capabilities) and an App Store provisioning profile, kept in the `certificates` branch like the others.
The fastlane lane does both by itself when it runs with `CT_WATCH=1` (see `fastlane/Fastfile`): it
registers the App ID with the API key, `match` creates and stores the profile, the lane runs
`watch_embed.py on` on its checkout, passes `CT_WATCH_PROFILE`, and `verify_export` checks the watch app,
its companion ID, version and build number in the IPA. The first run that creates the profile writes to the
`certificates` branch, so it must be a real `beta` run (the read-only dry run cannot create it).
