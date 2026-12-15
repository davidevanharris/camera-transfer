# Status language, errors, empty screens and top bars

One way to say how things stand, used on every screen. Code: `StatusKind` and `StatusWording`
(Core/Shell/StatusWording.swift), `StatusStyle`, `StatusLabel`, `StatusBadge` (UI/Shell/StatusStyle.swift).

## The four states

Always a symbol **and** a word. Never colour alone.

| State | Symbol | Colour | Word | Use for |
|---|---|---|---|---|
| done | `checkmark.circle.fill` | green (`dsSuccess`) | Done | finished with nothing left to do |
| paused | `pause.circle.fill` | amber (`dsWarning`) | Paused | stopped, can carry on (system paused, you stopped it, phone locked) |
| needs you | `exclamationmark.circle.fill` | red (`dsDanger`) | Needs you | something only the person can fix (space, permission, failed items) |
| running | progress ring or spinner | accent | Running, or a verb with a count | work in progress |

```swift
StatusLabel(kind: .running, text: "Importing 12 of 80", progress: 0.15)
StatusBadge(kind: .needsYou)                      // capsule, for lists
StatusWording.kind(for: historyEntry)             // import / Wi-Fi outcome -> state
```

## Wording table

| Situation | Say | Don't say |
|---|---|---|
| work with a count | Importing 12 of 80 · Downloading 3 of 10 · Adding to Photos 5 of 40 | 12/80, Processing… |
| work without a count yet | Importing · Analysing photos | Please wait |
| several things running | 2 running | Multiple tasks in progress |
| finished | Done | Success!, Completed successfully |
| finished, some failed | Needs you · 2 items didn't import | Error, Partial failure |
| stopped, can resume | Paused · 22 left to import | Interrupted, Cancelled |
| time left | Estimating… → About 4 min left | 3:59 remaining, jumping figures |
| undo | Deleted 3 files · Undo | Action completed. Tap to revert. |

Rules: sentence case for statuses; numbers as digits; "photo", "video", "item" (one Photos item may be
a RAW+JPEG pair); "this app" and "Photos" (not "the library", "the gallery").

## Time left (`TimeEstimate`, `TimeEstimateText`)

Shows "Estimating…" until at least 5 s and 4 samples have passed and the projected finish holds still
(within 25 %), then one rounded figure that counts down and is replaced only when the new figure is
clearly different. Feed it `add(done:total:at:)` with every progress report.

## Errors (`PlainError`, `PlainErrorCard`)

Every error answers three questions, then offers one primary button:

1. **What happened** (as the card's title, with the "needs you" symbol): "Couldn't add 3 files to Photos"
2. **What is safe**: "The files are still in this app. Nothing was changed in Photos."
3. **What to do**: "Allow adding in iOS Settings › Photos, then try again."
4. **One primary button**: "Try Again" or "Open Settings". Dismiss (×) is always there; no second button.

No codes or domains in the card (they go to the log and the shareable report).

## Empty screens

An empty screen says what will appear there and offers the **one** action that fills it:
"No files from the GR IV in this app" + "Get Photos from a Camera"; "Nothing matches the filter" +
"Show All"; history search with no match + "Clear Search". Use `EmptyStateView { Button(...) }`.

## Top bars

| Bar | Leading | Title | Trailing |
|---|---|---|---|
| Tab root | none | Large | Select (where there is a grid), then **More** (`ellipsis`) |
| Pushed page | Back | Inline | More, only if it has items |
| Selecting | Back | "3 Selected" | **Done** (bold, where Select was). Actions move to the bottom bar |
| Sheet to read or browse (Settings, History, Activity, Shortcuts) | Back on pushed pages | Inline | **Close** (`xmark`, `CloseButton`) on every page |
| Decision sheet, Welcome, What's New | none (Welcome: Skip at the top right on pages 1 and 2) | none | none: one filled button at the bottom, then Not Now / Cancel |

- The More menu (`RootMoreMenu(app:)`) is the same on every tab root: the screen's own extra items
  first, then Settings, History, What's New, Help; iPad adds Keyboard Shortcuts. No gear buttons.
- The primary action is never in the top bar: one filled button at the bottom.
- Accessibility labels: "More", "Close", "Back", "Select", "Done".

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
