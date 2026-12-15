# Status language, errors, empty screens and top bars

One way to say how things stand, used on every screen. Code: `StatusKind` and `StatusWording`
(Core/Shell/StatusWording.swift), `StatusStyle`, `StatusLabel`, `StatusBadge` (UI/Shell/StatusStyle.swift).

## The ten states (design spec v2, `OperationStatus` = `StatusKind`)

Always a symbol **and** a word. Colour is on the icon only; the word uses the label colour. Red only
for "Couldn't …". `StatusTone.danger` stays only for delete buttons.

| State | Word | SF Symbol | Colour (light / dark) |
|---|---|---|---|
| preparing | "Checking Card A…" | progress spinner (`circle.dotted` with Reduce Motion) | accent |
| waiting | Waiting | `clock.fill` | grey #636366 / #98989D |
| running | Importing / Backing Up / Analyzing (with a count) | determinate ring | accent |
| paused | Paused | `pause.circle.fill` | grey |
| needsYou | Needs You | `exclamationmark.circle.fill` | amber #B86A00 / #FF9F0A |
| couldnt | Couldn't Read Card A, Couldn't Back Up | `xmark.octagon.fill` | red #D92D20 / #FF6961 |
| partlyDone | Partly Done | `circle.lefthalf.filled` | amber |
| done | Done (only if something was added or made) | `checkmark.circle.fill` | green #248A3D / #30D158 |
| nothingNew | Nothing New / No Matches | `minus.circle.fill` | grey |
| stopped | Stopped | `stop.circle.fill` | grey |

Note: the owner's first brief had four states (done green, paused amber, needs you red, running
accent). The design decisions of 15 Dec (DESIGN-RULES 9 and 10) replaced it with the ten above.

```swift
StatusLabel(kind: .running, text: "Importing 12 of 80", progress: 0.15)
StatusBadge(kind: .needsYou)                      // capsule, for lists
StatusWording.kind(for: historyEntry)             // import / Wi-Fi outcome -> state
```

- Needs You always comes with a reason, what is safe, and one action.
- Failed work: "Try 12 Photos Again". Paused work: "Resume Import". Ending: "End Import…" in More, confirmed.
- Photo marks (Undecided, Suggested, Kept, Rejected, Favorite) are marks on photos, never statuses.

## Wording table

| Situation | Say | Don't say |
|---|---|---|
| work with a count | Importing 12 of 80 · Downloading 3 of 10 · Adding to Photos 5 of 40 | 12/80, Processing… |
| work without a count yet | Checking Card A… · Analyzing photos | Please wait |
| several things running | 2 Running · Import · Backup | Multiple tasks in progress |
| finished | Done | Success!, Completed successfully |
| finished, some failed | Partly Done · 2 items couldn't be imported | Error, Partial failure |
| stopped, can resume | Paused · 22 left to import | Interrupted, Cancelled |
| time left | Estimating… → About 4 min left | 3:59 remaining, jumping figures |
| undo | 3 items deleted from this app. Undo | Action completed. Tap to revert. |

Rules: title case for status words and buttons; numbers as digits; "item" when videos may be included,
"photo" when only photos, "file" only for physical originals; "Stored in This App", "Not yet in Photos",
"Photos" (Apple's library). Never write "never uses the internet", "never changes a photo", "safe to
format", "resumes by itself".

## Bottom stack

Tab bar plus at most one slot row above it (`ShellBottomAccessory`). Priority: Undo message (8 s),
the screen's main button, the activity pill. When Undo (or a button) takes the slot and something runs,
activity shrinks to a 54 pt ring at the row's end. The pill is hidden on the screen that owns the work.
No shake to undo; ⌘Z while the message shows (not in Cull, which has its own ⌘Z).

## Time left (`TimeEstimate`, `TimeEstimateText`)

Shows "Estimating…" until at least 5 s and 4 samples have passed and the projected finish holds still
(within 25 %), then one rounded figure that counts down and is replaced only when the new figure is
clearly different. Feed it `add(done:total:at:)` with every progress report.

## Errors (`PlainError`, `PlainErrorCard`)

Every error answers three questions, then offers one primary button:

1. **What happened** (as the card's title, with the "Couldn't …" symbol): "Couldn't add 3 files to Photos"
2. **What is safe**: "The files are still in this app. Nothing was changed in Photos."
3. **What to do**: "Allow adding in iOS Settings › Photos, then try again."
4. **One primary button**: "Try 3 Files Again" or "Open Settings". Dismiss (×) is always there; no second button.

No codes or domains in the card (they go to the log and the shareable report).

## Empty screens

An empty screen says what will appear there and offers the **one** action that fills it:
"No files from the GR IV in this app" + "Get Photos from a Camera"; "Nothing matches the filter" +
"Show All"; history search with no match + "Clear Search". Use `EmptyStateView { Button(...) }`.

## Top bars

- Back = previous screen (top-left chevron). Close = dismiss a sheet or workspace (`xmark`, top-right,
  `CloseButton`), on every page of a sheet; no "Done" to dismiss. Collapse (`chevron.down`, top-right) =
  minimise a running operation to the pill. None of them pauses, ends or loses anything.
- Tab roots: Select (text, where there is a grid) left of **More** (`ellipsis`, `RootMoreMenu(app:)`).
  More holds the screen's own actions first, then (option A, `ShellOptions.settingsInMoreMenu`)
  Settings, History, What's New, Help; iPad adds Keyboard Shortcuts. No gear buttons.
- Selecting: Select becomes **Done** in place; actions move to the bottom bar.
- The main action is never in the top bar. Decision sheets: verb, then Cancel at the bottom (a trailing
  Close replaces Cancel if the sheet already has two bottom controls). Welcome and What's New: one
  Continue at the bottom.
- Titles under 15 characters. Accessibility labels: "More", "Close", "Back", "Select", "Done".

## The activity pill and Undo (for other areas)

Report running work in one line each (`ActivityCenter.shared`):

```swift
ActivityCenter.shared.update(.videoAnalysis, verb: "Analysing videos", done: 3, total: 12, place: .cull)
ActivityCenter.shared.end(.videoAnalysis)
```

Post reversible actions (`UndoCenter.shared`):

```swift
UndoCenter.shared.post("Rejected 4 photos") { session.restore(previous) }
```
