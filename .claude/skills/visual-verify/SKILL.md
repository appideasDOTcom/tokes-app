---
name: visual-verify
description: Render or inspect Tokes' UI off-screen — screenshot the menu bar item, popover or Settings driven by synthetic usage data, and measure a capture (placeholder plates, crop bands, alpha mattes) rather than eyeballing it. Use when a change affects the status item icon/label, PopoverView or SettingsView and you need visual proof rather than only unit tests (especially while the usage API is 429ing so the real app draws nothing), or when handing captures to the designer and a claim about what they contain has to be checkable.
---

# Visually verifying a Tokes UI change

Unit tests cover the pure functions (`StatusItemController.makeIcon`/`makeTitle`,
`MenuBarLabel`), but they can't show that the real status item or Settings form
renders. The app also can't demonstrate itself when the usage endpoint is
rate-limiting — there's no snapshot to draw.

The technique: compile the app's own sources together with a throwaway
`main.swift`, inject a synthetic `UsageSnapshot`, and `screencapture` the result.
This drives the *real* `StatusItemController` / `SettingsView`, not a stand-in.

## Start from the committed harness

`harness-template.swift` beside this file is a complete, working harness
(2026-11-01): it renders the popover with a settings key on and off via
`ImageRenderer`, the menu bar icon at 8x, and Settings scrolled to the
Behavior section via `cacheDisplay`, and prints the `MenuBarContent` for each
state. Copy it to `<scratchpad>/demo/main.swift`, change the key and the
limits, compile as below. One thing it measured that the Picker section
further down does not say: a **windowless** `NSHostingController` exposes
**zero** `NSPopUpButton`s in its subtree, so the picker-options assertion
needs a window — and the unit tests already pin those options through
`MenuBarLabel.available`, which is the better check anyway.

## Compiling a harness

Put the harness in the scratchpad, in a file named exactly `main.swift`
(top-level code is only legal in that filename), then:

```bash
SCRATCH=<your scratchpad>
mkdir -p "$SCRATCH/demo"   # harness lives at $SCRATCH/demo/main.swift

cd /path/to/tokes
bash -c 'SRC=$(ls Sources/Tokes/*.swift Sources/Tokes/Views/*.swift | grep -v "main.swift"); \
  swiftc -o "'"$SCRATCH"'/VisualVerify" $SRC "'"$SCRATCH"'/demo/main.swift"'
```

Three things that bite:

- **Wrap the compile in `bash -c`.** zsh does not word-split an unquoted `$SRC`,
  so `swiftc $SRC` passes every filename as one argument and fails with
  `error opening input file 'Sources/Tokes/AppDelegate.swift\nSources/...'`.
- **Exclude `Sources/Tokes/main.swift`** — it's the app's entry point and would
  collide with the harness.
- **Never name the output binary `Demo`.** APFS is case-insensitive, so it
  collides with the `demo/` harness directory and the link fails with
  `errno=21 (Is a directory)` — an error that doesn't name either path.
  `VisualVerify` above is chosen to collide with nothing. (Its defaults domain
  is then `~/Library/Preferences/VisualVerify.plist` — see cleanup below.)

Expect deprecation warnings from the app sources; filter with `grep -E "error:"`.

## Keeping the harness out of real user data

- `HistoryStore(directory:)` takes an override — point it at the scratchpad so
  the real Application Support history is untouched.
- Construct `UsagePoller` but **never call `start()`**: `StatusItemController`
  requires a poller, and an unstarted one makes no network calls.
- An unbundled `swiftc` binary gets its own defaults domain named after the
  executable. Clean up afterwards or they linger:
  `rm -f ~/Library/Preferences/<ExecutableName>.plist`
- Verify the real domain is untouched: `defaults read com.appideas.tokes`

## Menu bar item

`pkill -x Tokes` first so only the harness's icon is in the bar, and relaunch the
real app with `./scripts/build.sh --run` when done.

Set `UserDefaults.standard` keys, build the controller, then assign
`state.snapshot`. To re-render after changing a default in-process, post the
notification the controller subscribes to:

```swift
defaults.set(MenuBarLabel.session.rawValue, forKey: SettingsKeys.menuBarLabel)
NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
```

Capture a screen region with `screencapture -x -R<x>,<y>,<w>,<h> out.png`.
`-R` is in **points from the top-left of the screen** — not AppKit's bottom-left
origin, which is the easy way to photograph your wallpaper instead. Status items
sit at the right end of the menu bar; capture wide first, then narrow the region
once you can see where the icon landed. `sips -z <h> <w>` upscales for reading.

## Settings window

`screencapture -x -o -l<CGWindowID(window.windowNumber)> out.png` captures one
window directly and avoids the coordinate problem entirely.

`SettingsView` is a fixed **`460x620`** and scrolls internally, so a taller
window will **not** reveal the Behavior section. Find the `NSScrollView` in the
hosting view's subtree and scroll it before capturing:

```swift
scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, doc.frame.height - scroll.contentView.bounds.height)))
scroll.reflectScrolledClipView(scroll.contentView)
```

### The credential sections are state machines, not static forms

Since the onboarding work, most of Settings' height is conditional, and a
screenshot only ever shows one branch. What renders depends on state the harness
must set up deliberately:

- **GitHub Copilot → Sign in with GitHub** renders one of five phases from
  `GitHubConnectModel.phase` (`idle`, `requesting`, `awaitingUser`, `connected`,
  `failed`). The model is a `@StateObject`, so drive it by setting
  `githubModel.keychainService` to a **test** service and seeding a
  `GitHubAppTokens` there — never the real slot, which holds the operator's
  live session.
- **The Claude section has no states to capture**: it is one paragraph
  (`SettingsView.claudeConnectionHelp`) and a Test Connection button, whatever
  is stored. The export walkthrough that used to live there was removed with
  the import path on 2026-11-30.

Both of these are cheaper to assert textually — the help text is a static
string, and `PopoverView.offersSettingsShortcut` is a pure static func — than
to photograph. Reach for a capture only when the question is genuinely about
layout.

### The Updates section and the popover's update banner (1.6.1+)

Both render from an `UpdateModel`, and every state is reachable with no
network and no install by scripting the model's two seams in the harness:

```swift
struct ScriptedChecker: UpdateChecking {
    let result: Result<ReleaseInfo, Error>
    func latestRelease() async throws -> ReleaseInfo { try result.get() }
}
struct FailingInstaller: UpdateInstalling {
    func install(_ r: ReleaseInfo, replacing c: AppVersion) async throws -> URL {
        throw UpdateError.signature("code failed to satisfy specified code requirement(s)")
    }
}

let m = UpdateModel()
m.currentVersion = AppVersion("1.6.1")
m.defaults = scratchDefaults                 // never .standard
m.installer = FailingInstaller()
m.relaunch = { _ in }; m.terminate = {}      // the defaults END THE PROCESS
m.checker = ScriptedChecker(result: .success(release("1.6.2")))
m.checkNow(); await m.settle()               // -> phase .available
// m.installAndRelaunch(); await m.settle()  // -> phase .failed(...), offer kept
```

Then `SettingsView(onCredentialsChanged: {}, updates: m, keychainService:
"com.appideas.tokes.tests", bookmarkDefaults: scratchDefaults, loadClaudeToken:
{ "tok" }, setLaunchAtLogin: { _ in }, launchAtLoginStatus: { false })` and
`PopoverView(state:, updates: m, …)`. States worth a frame: idle (model never
asked), up to date (`release("1.6.1")`), available, a failed check
(`.failure(UpdateError.rateLimited)`), a failed install. Drive it from a
`Task { @MainActor in … }` before `app.run()` - `settle()` is async.

- **No scrolling needed: Updates is the first section**, so an unscrolled
  460x620 hosted capture shows it whole in every state. It is first *because*
  of a capture: at the bottom, the render showed the Install button below the
  fold. (In that same harness the scroll-to-bottom snippet above did not move
  the form; the cause was not investigated because the section moved instead.
  If you need Behavior in frame, verify the scroll took before trusting the
  picture.)
- The banner's `Update…` button is an ordinary bordered button and the banner
  renders correctly on the hosted path. Size the hosting view from
  `fittingSize`: the popover is 48pt taller with the banner than without.
- `scripts/screenshots.sh` passes no `updates:`; its Settings frames show the
  idle Updates section with the version of whatever built the harness.

## Before building a harness: the popovers are already rendered, both ways

`scripts/screenshots.sh` writes every app state to
`build/appstore/states/`, and since 2026-08-21 it renders the popovers **twice**,
because no single path can give correct header chrome above 1x (next section):

| File | Path | What you get |
|---|---|---|
| `popover-{near-limit,both-sources}-{light,dark}.png` | `ImageRenderer` @9x/6x | real resolution, **placeholder plates in the header** |
| `popover-*-hosted-{light,dark}.png` | hosted + `cacheDisplay` @1x | header correct, **true 1x** (320pt wide) |

The operator ruled that the app is not changing to suit the capture tool
(`.borderless` stays — `docs/FOLLOW-UPS.md`), so this is settled, not a bug
awaiting a fix. Crop the header off the crisp pair, or place the hosted pair.
On Retina hardware the hosted pair becomes a real 2x and the trade disappears.

## Which render path — and what each one silently breaks

Two ways to capture SwiftUI off-screen. They are **not** interchangeable, and a
view with both a grouped `Form` and symbol buttons cannot be captured correctly
at high resolution by either. Pick knowing what you're buying:

| | `ImageRenderer` | hosted view + `cacheDisplay` |
|---|---|---|
| Real resolution at the requested scale | **yes** | **no** — 1x rasterisation, upscaled |
| Grouped `Form` (`SecureField`/`Toggle`/`Picker`) | **blank page** | renders |
| `Image(systemName:)` in a `.buttonStyle(.borderless)` button | **yellow placeholder plate** | renders correctly |
| Scrollable content | can't scroll it | can (see above) |

**The placeholder trap shipped in two App Store screenshots** and survived four
review passes, because it sat in the window chrome while everyone checked
content. It is *not* "ImageRenderer can't do SF Symbols" — measured, all of
these render fine: bare `Image(systemName:)`, `.imageScale`, `Label(systemImage:)`,
`Image(nsImage:)`, and `.buttonStyle(.plain)`. **Only `.borderless` breaks.**

The uploader that refused such frames went with the App Store pipeline
(retired 2026-11-30), so nothing checks for it automatically any more. If you
render popovers here, check for it the same way — saturated yellow, safe against
brand orange and the severity colours:

```python
r > 200 and g > 170 and b < 90 and abs(r - g) < 70
```

**Controls always draw inactive.** An `.accessory` harness never activates, so
`Toggle(isOn: true)` captures **grey, not accent blue**. Five approaches all
measured at zero accent pixels — overriding `isKeyWindow`/`isMainWindow`,
`.environment(\.controlActiveState, .key)` and `.active`, swizzling
`-[NSApplication isActive]`, and `window.makeKey()`. Only `NSApp.activate(...)`
works and that steals focus. Don't re-litigate this; supply the state at
composition time if it's needed.

`ImageRenderer` is main-actor isolated — wrap probe code in
`MainActor.assumeIsolated { }` or it won't compile.

## Measuring a render instead of eyeballing it

Two techniques that answered questions a screenshot couldn't, both cheap:

- **Is this render blank / does it contain X?** Count pixels differing from the
  modal (background) colour, plus distinct colour count. A blank `ImageRenderer`
  page reads 0.00% non-background and 1 colour; a working control render reads
  ~3.6% and 300+ colours. Always look at the image too — a first detector here
  counted a red severity dot as a placeholder plate.
- **Where are the section boundaries?** Classify each pixel row as grouped-`Form`
  card (light grey) vs page (white) by sampling a few x positions clear of text,
  then print the runs as percentages of height. That located every Settings
  section boundary to the point, which is what the designer needed to re-derive
  a store-frame crop — and it agreed with their independent edge detection to
  within 0.1%.

No PIL or numpy on this machine. Two routes, and the second is usually the
better one here: stdlib Python via `sips -s format bmp` then parse the header and
slice raw rows (no decompression, no PNG un-filtering), **or** a Swift script run
interpreted — AppKit's `NSBitmapImageRep.colorAt(x:y:)` is already available and
needs no build step. Either way, sample a full-resolution grid rather than
downscaling first, or a small feature gets averaged away into its surroundings.

The Swift route is committed as `inspect-capture.swift` beside this file, so the
common questions don't need re-deriving:

```bash
swift .claude/skills/visual-verify/inspect-capture.swift plates <png…>   # placeholder plates + bbox as % of height
swift .claude/skills/visual-verify/inspect-capture.swift probe  <png…>   # size + RGBA at three points
swift .claude/skills/visual-verify/inspect-capture.swift matte  <in> <out> 0.12 2
swift .claude/skills/visual-verify/inspect-capture.swift crop   <in> <out> 0 0 320 40 4
```

**`matte` is not a nicety — budget for it.** The `--states` output preserves
alpha deliberately, so a *dark*-appearance capture is near-white ink on nothing:
open it in anything that mattes on white and it reads as "every label is
missing", which is alarming and wrong. Composite onto ~0.12 grey before judging
one. (Building the `NSColor` for that composite: `NSColor(deviceRed:…)`, never
`NSColor(red:…)` — the latter has no colour space and logs
`Unrecognized colorspace number -1` once per pixel.)

And when you need to prove a glyph *renders* rather than that a plate is absent,
`crop` the region and look at it. "0 plate pixels" is equally true of a header
drawn correctly and a header with no buttons in it at all.

## Asserting a Picker's options (better than a screenshot)

A SwiftUI `Picker` in a `Form` is backed by an `NSPopUpButton`, but **its
`itemTitles` are empty until the menu opens** — so searching the view tree for a
button whose titles contain a known option silently finds nothing. Locate it by
index among the popups instead, `performClick(nil)`, then read the titles a
moment later:

```swift
picker = popUpButtons(hosting.view)[1]   // e.g. 2nd popup in Behavior
picker?.performClick(nil)
// ...later: print(picker?.itemTitles.joined(separator: " | "))
```

This prints the live option list, which is stronger evidence than a photo of an
open menu and doesn't depend on window coordinates.

## Don't steal focus

`NSApp.activate(ignoringOtherApps:)` yanks focus from whatever the user is doing,
and they may be working in another session on the same machine. It's needed to
open a popup menu, but call it once and keep harness runs short — don't iterate
on a broken harness while it repeatedly raises windows. Prefer the textual
assertions above where they'd answer the question.
