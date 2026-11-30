## Tokes - An AI Token Monitor for macOS

A tiny menu bar app (in the spirit of [stats](https://github.com/exelban/stats)) that shows your
Claude and GitHub Copilot plan usage at a glance: the three limits your **Claude account plan**
carries — **Session (5 hr)**, **Weekly (7 day)**, and the **weekly model-scoped** limit
(currently "Fable"). These are plan-wide, not Claude Code's: claude.ai and the Claude apps
draw down the same buckets. Optionally it also tracks your **GitHub Copilot** usage —
AI credits (or premium requests, on a grandfathered plan) against your monthly allowance.

- **Menu bar icon**: up to three vertical bars (Session · Weekly · Model; the Session and
  Model bars disappear when those limits are hidden in Settings), filled bottom-up and
  colored by severity (green → orange ≥ 60% → red ≥ 85%). Optional text label showing one
  percentage — either the highest of them, or a specific limit you pick in Settings. With
  Copilot enabled, its bar appears behind a thin divider so the provider groups read
  separately.
- **Hover** the icon to drop down a popover with a line chart per limit (session chart shows
  the last 6 hours, weekly/monthly charts the last 7 days), current percentage, and reset
  countdowns. When both providers report, sections are grouped under **Claude** /
  **GitHub Copilot** headings and Copilot's chart line is dashed so the two are easy to
  tell apart. **Click** to pin the popover; click outside or click the icon again to dismiss.
- **Right-click** for Refresh / Settings / Check for Updates / Quit.
- **Settings** (gear in the popover): Copilot on/off and its credential source, refresh interval,
  launch at login, software update (see *Updates* below), and **Show in menu bar** — off, the highest value, or one specific
  measurement (Session, Weekly, the model-scoped weekly, or Copilot Premium). The
  session, model-scoped and Copilot entries are offered only while those are switched on
  (hide the session limit on a plan without a 5-hour window, such as Claude Ultra); if the
  measurement you picked isn't in the current snapshot, the menu bar shows the icon alone
  rather than another limit's number. The **first launch ever** opens Settings by itself.

### How it gets the numbers

`docs/CREDENTIALS.md` is the authority on everything in this section — the current
mechanism for both providers, the invariants, and the designs already eliminated by
measurement. What follows is the summary.

#### Claude

Tokes polls `https://api.anthropic.com/api/oauth/usage` — the same endpoint the Claude Code
VS Code extension uses for its Account & Usage panel — and reads the `limits` array
(`session`, `weekly_all`, `weekly_scoped`).

**There is nothing to set up.** Tokes uses the sign-in Claude Code already has on your Mac:
`~/.claude/.credentials.json` if present, otherwise the `Claude Code-credentials` keychain
item (via `/usr/bin/security` first, whose keychain approval survives rebuilds of an
ad-hoc-signed app, then the Security framework). macOS may ask you to allow keychain access
on first use — choose **Always Allow**. So the one requirement is that **Claude Code is
installed and signed in**; there is no token to paste and no file to import.

Tokes only reads that sign-in. It never refreshes it, stores no copy of it, and sends it
nowhere but Anthropic's own API.

Two things to know, stated plainly:

- **When the sign-in expires, send Claude Code a prompt.** Claude Code refreshes an expired
  sign-in only while answering a request, so opening it is not enough. Tokes picks up the
  refreshed sign-in on its next poll and tells you this when it happens.
- **Anthropic does not sanction this.** There is no supported way for a third-party tool to
  read subscription usage, and the endpoint is undocumented; it can change or close without
  notice. `docs/CREDENTIALS.md` sets out exactly where that stands.

#### GitHub Copilot

**Sign in with GitHub**, in the app — RFC 8628 device flow against Tokes' own GitHub App
("Dev Tokes"), which holds exactly one fine-grained permission: *Account → Plan: read*. It
cannot see your code, repositories, or issues. Tokes stores the token pair in its own
keychain item and refreshes it itself, so this path stays connected with no further action.

Usage comes from GitHub's documented per-user billing reports,
`GET /users/{login}/settings/billing/{meter}/usage` — the `ai_credit` meter first, falling
back to the legacy `premium_request` meter. Three consequences of those reports carrying
raw quantities only:

- **The allowance is not queryable and neither is your plan**, so you pick it in Settings
  (Pro 1,500 / Pro+ 7,000 / Max 20,000 AI credits; 300 / 1,500 / 1,500 premium requests;
  or a custom figure) and the percentage is measured against that choice. If the percentage
  looks wrong, check the plan picker before suspecting the arithmetic.
- **The reset date is derived**: both meters reset at 00:00 UTC on the 1st.
- **An organization-provided Copilot seat has no per-user billing data at all** — that seat
  is billed to the organization and GitHub exposes nothing per user. Tokes says so in as
  many words rather than showing 0%.

Three other sources are offered: **editor sign-in / gh CLI**, which reads
`~/.config/github-copilot/apps.json`, then `hosts.json`, then `gh auth token`, and polls
`https://api.github.com/copilot_internal/user` (the endpoint editor Copilot plugins use)
instead of the billing reports — it is the default for a fresh install because it needs no
sign-in; **importing a Copilot config file** in an open panel; and **pasting a GitHub
token** manually.

#### History

The APIs only report *current* utilization, so Tokes records a local sample on every poll
(`~/Library/Application Support/Tokes/history.jsonl`, pruned to 8 days) to draw the charts. Charts fill in as
the app runs, and read "Collecting history…" until there are enough points.

### Install via Homebrew

```sh
brew install --cask appideasDOTcom/tap/tokes
```

The build is Developer ID signed and notarized, so it opens without a Gatekeeper
prompt. Type the full `appideasDOTcom/tap/tokes` name: on Homebrew 7 or newer that
is what tells Homebrew you trust the cask.

Homebrew is the only distribution channel. There is no Mac App Store version: Apple's
sandbox rules forbid reading Claude Code's sign-in, which is the one Claude path that
works without setup (`docs/retired/app-store-2026-11-30.md`).

### Updates

Tokes updates itself — no Terminal, no download page. **Settings → Updates → Check for
Updates** asks GitHub for the newest release; if there is one, **Install and Relaunch**
downloads it, verifies it, replaces the app where it sits, and restarts it. That is the
whole procedure.

- **It also looks on its own**: once when it starts and once a day after that, unless you
  turn off *Check for updates automatically*. When it finds a newer version the popover
  says so, with an **Update…** button that opens Settings. **Nothing is ever installed
  without your click.**
- **What it trusts is the code signature, not the download.** An update is installed only
  if the app inside the zip is signed by APPideas' Apple Developer ID team and notarized
  by Apple — the same check Gatekeeper makes — and is the announced version and newer
  than the one running. A tampered, re-signed, mislabeled or older build is refused and
  your copy is left exactly as it was.
- **What it sends**: one anonymous request to
  `api.github.com/repos/appideasDOTcom/tokes-app/releases/latest` per check — no token, no
  account, not even the version you run — and, only when you click install, a download of
  the release zip from `github.com` (GitHub serves the file from
  `release-assets.githubusercontent.com`).
- **Homebrew users**: the cask is marked `auto_updates`, so `brew upgrade` leaves Tokes to
  update itself. The first build with the updater is **1.6.1** — from 1.6.0, run
  `brew upgrade --cask appideasDOTcom/tap/tokes` one last time.
- If Tokes sits somewhere your account cannot write to, it says so instead of updating;
  an administrator has to install that one.

The mechanism is ~400 lines in `UpdateChecker.swift`, `UpdateInstaller.swift` and
`UpdateModel.swift` — there is no updater framework and still no third-party code in the
shipped app. `scripts/e2e-update.sh` proves it end to end against the published release.

### Build & run

**Requires Xcode 26 or newer** — only its `actool` can compile the `.icon`
package, so an older toolchain aborts the build rather than shipping a bundle
with no icon. Swift 6 toolchain; targets macOS 14+; the build is universal
(arm64 + x86_64).

```sh
./scripts/build.sh --run          # builds build/Tokes.app and (re)launches it
```

The app icon is built from `packaging/icon/Tokes.icon` (an Icon Composer package)
by `actool`, which derives both the macOS 26 layered rendition and the legacy
`.icns` from that single source. See `packaging/icon/README.md`.

To install permanently:

```sh
cp -R build/Tokes.app /Applications/
```

Then enable "Launch at login" in Settings.

### Tests

```sh
./scripts/test.sh
```

The suite lives in `Tests/TokesTests/`, fully separated from app code. It covers the API
response mapping and date parsing for both providers (Claude usage and Copilot
entitlement), the HTTP layers (via a mock `URLProtocol` — no network), history
persistence/pruning (temp directories), the GitHub device-flow sign-in end to end (device
code, polling, token rotation persisted before use, and a dead session surfacing as
"not connected"), credential parsing/caching for both Claude Code
and Copilot config files plus Tokes' own keychain items (a test-only service, never the
real one — including `SettingsView`, whose `onAppear` reads that slot on every render
and is pointed at the test service for exactly that reason), poller behavior (retry-on-401, 429 backoff, in-flight
coalescing, dual-provider merging with stale carry-forward — via injected mocks), the
menu bar icon (including rasterized pixel checks of severity colors and the provider
divider), chart downsampling, settings defaults, hosting-controller smoke tests of
the SwiftUI views, and the app icon build pipeline (the Icon Composer package
compiles under `actool` into both shipping forms, with the plist keys the bundle
needs — all failure modes there are silent ones), the imported Copilot config file
(bookmark round-trip including token rotation and atomic replacement), the Copilot
credential-source dispatch, the settings migration that retires the old Claude
sources, the Test
Connection buttons' resolve-fetch-report path, the poller's timer and observer
lifecycle (a settings change reschedules, a Copilot toggle re-polls, waking from
sleep polls, `stop()` silences all of it), the Settings import/forget flow end to
end into the providers, and the security-scoped bookmark's refresh rule (a stale
refresh must not downgrade a scoped grant to a plain one). The in-app updater is
covered from the version comparison up: the release feed's parsing and its refusals (a
pre-release, a foreign download host), the installer run for real against ad-hoc-signed
fixture bundles built on the spot (a verified newer release is swapped in; an unsigned,
tampered, mislabeled, older or symlinked one leaves the installed copy untouched), the
daily-check schedule against an injected clock, and the Settings buttons driving all of
it. The interaction layer
is tested for real via ViewInspector (a test-only dependency): Settings' toggles,
buttons, and `onChange` handlers are driven against the live view hosted in a
windowless controller, and the status item controller is exercised against a
real `NSStatusItem` — subscriptions redrawing the actual button, hover
scheduling proven never to show a popover, opening the popover proven never to
poll (only its refresh button does), and the context menu wired to a real
poll. Tests touch no live credentials and make no network calls; every class
uses a UUID in its `UserDefaults` suite name, but the suite is still not safe
under `swift test --parallel` — the keychain test service and the standard
defaults behind `@AppStorage` are shared across worker processes.

The one thing deliberately untested is the reader of Claude Code's sign-in itself: it
reads the real credential of whoever runs the suite, so everything above it takes an
injected loader instead.

### License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Chris Ostmo / appideas.com.

The release is built from this MIT-licensed source with nothing proprietary
added. The one third-party dependency,
[ViewInspector](https://github.com/nalexn/ViewInspector), is also MIT and is a
**test-only** dependency — it is linked into the test target alone and ships in
no build, so the shipped binaries carry no third-party code.
