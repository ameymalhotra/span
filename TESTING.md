# Testing

Two test targets, both in the `TimeManager` scheme.

- **`SpanTests`** — unit tests (Swift Testing). Fast, reliable, run these.
- **`SpanUITests`** — XCUITest driving the shipped app. See the caveat below.

## Running the unit tests

```sh
xcodebuild test -project TimeManager.xcodeproj -scheme TimeManager \
  -destination 'platform=macOS,arch=arm64' -only-testing:SpanTests \
  -derivedDataPath /tmp/TimeManagerBuild ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=YES
```

465 unit tests in 26 suites, about three seconds (excluding build and launch).

## Nothing touches your real data

`ModelStack.storeURL()` honours a `SPAN_STORE_DIRECTORY` environment
variable. The scheme's test action sets it, so a test run opens a store under
`/tmp` instead of `~/Library/Application Support/TimeManager`; unit tests that
need a real file build their own temporary store. `NotificationService` no-ops
under `SPAN_TESTING` so a run never schedules a real reminder or asks for
notification permission.

The test action also pins `TZ=America/Los_Angeles` and `en_US`, because the
formatters and the DST cases depend on both.

After a run, `~/Library/Application Support/TimeManager/TimeManager.store`
should be untouched and there should be no `Recovered-*.store` beside it.

## The UI tests need a stable code signature

UI tests are compiled alongside the unit tests. Running them requires macOS
to trust the app for automation; the current ad-hoc signature does not retain
that trust across builds.

Span is unsandboxed and signed ad hoc (`CODE_SIGN_IDENTITY="-"`), so **every
rebuild produces a new code signature**. macOS keys the Accessibility grant to
that signature, which is the same reason the README says to sign rather than
pass `CODE_SIGNING_ALLOWED=NO`. Once the grant lapses, the runner fails every
test with:

```
Failed to load AX for com.ameymalhotra.timemanager: Not authorized for
performing UI testing actions.
```

The failures are fast and total — whole suites fall over in fractions of a
second — and they say nothing about the app.

To run them, sign with a stable identity (a Developer ID or a development
certificate) so the grant survives rebuilds, then authorise the app once under
System Settings → Privacy & Security → Accessibility:

```sh
xcodebuild test -project TimeManager.xcodeproj -scheme TimeManager \
  -destination 'platform=macOS,arch=arm64' -only-testing:SpanUITests \
  -derivedDataPath /tmp/TimeManagerBuild \
  CODE_SIGN_IDENTITY="Developer ID Application: …" DEVELOPMENT_TEAM=…
```

They also drive the real cursor and keyboard, so they need the machine to
themselves — anything that steals focus mid-test fails that test.

## What the UI tests cover

Onboarding and its five steps, every sidebar destination, the keyboard
shortcuts (⌘N ⌘B ⌘T ⌘[ ⌘]), day navigation and the date popover, the session
lifecycle through to the review sheet, block creation, renaming, deletion and
persistence across a relaunch, and the settings and category surfaces. The Log cases cover creating and saving
entries, relaunch persistence, session handoffs, drafts across navigation, the
review keyboard shortcut, and the zero-tab state. Notebook cases cover writing
and reopening notes, searching contents, linked notes, and separate-window reuse.
The 1.10.3 notebook UI run was stopped at the user's request after failures
in XCUITest's handling of Notification Center banners; end-to-end UI verification
remains incomplete. Timeline gesture UI cases have been compiled but require stable
signing to run. Timeline cases also cover double-click creation and opening,
right-click creation, and Escape. Log cases verify that Start Session keeps the
project it was opened from.

Notebook interaction tests also send a mouse event to a checkbox glyph in a
native window, check that adjacent text and blank space do not toggle it, and
verify multi-paragraph checklists, Return to continue/exit/split, caret preservation,
undo/redo, archived-editor protection, underline, strikethrough, removing links,
and independent duplicate documents. The notebook UI suite includes checklist
continuation, exiting, and persistence after relaunch.

Notebook unit tests cover rich-text and checklist round trips, native formatting
and undo/redo, text colours across reloads, shared drafts, autosave and failure recovery, search and pinning,
entry links, deletion rules, read-only stores, and migration from a frozen 1.9
schema. Additional cases cover click-to-create snapping at different zooms,
midnight and DST boundaries, inspector placement inside the viewport, and
session deletion with active timers and linked writing. All stores and
preferences used by these tests are disposable.

The menu bar panel and the HUD are not covered: both live outside the app's
main window and are impractical to address reliably from XCUITest.

The timer lifecycle suite also verifies direct and cross-context deletions,
stale controls and reviews, paused reminders, break/resume transitions, and
preserving the current timer when historical work is changed. The session UI
suite includes deleting the running timeline session and starting new work;
this case compiles but still requires stable signing to execute.

Pause regression tests verify that a 40-minute session with a 3-minute pause
displays 40 minutes of work, that long pauses preserve the remaining countdown,
that resumed sessions ignore idle time from the pause, and that launch recovery
preserves explicitly paused sessions.

Focus noise tests cover default playback, starting with pink noise disabled,
live toggling, pause/resume, breaks, deletion, automatic completion, shutdown,
retrying audio failures, and switching sounds while playing, muted, or paused.
A deterministic sample test checks bounded output and pink noise's reduced
high-frequency energy. An offline engine test verifies both sounds reach the
output mixer with nonzero samples. Tests never emit audio; physical
output, system volume changes, and device switching require a manual check.

## What is not tested

`ActivityTracker`'s sampling loop (`NSWorkspace` observers, `CGEventSource`
idle detection, `AXUIElement` window titles), `HUDController`'s window geometry
persistence, and `AccessibilityPermission` all talk straight to system APIs
with no injection point. Testing them would mean a dependency-injection
refactor rather than a test.
