# Building and testing Tokes

## Build & run

**Requires Xcode 26 or newer** — only its `actool` can compile the `.icon`
package, so an older toolchain aborts the build rather than shipping a bundle
with no icon. Swift 6 toolchain; targets macOS 14+; the build is universal
(arm64 + x86_64).

```sh
./scripts/build.sh --run          # builds build/Tokes.app and (re)launches it
```

The app icon is built from `packaging/icon/Tokes.icon` (an Icon Composer package)
by `actool`, which derives both the macOS 26 layered rendition and the legacy
`.icns` from that single source. See [`packaging/icon/README.md`](../packaging/icon/README.md).

To install permanently:

```sh
cp -R build/Tokes.app /Applications/
```

Then enable "Launch at login" in Settings.

## Tests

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

## Third-party code

The release is built from this MIT-licensed source with nothing proprietary
added. The one third-party dependency,
[ViewInspector](https://github.com/nalexn/ViewInspector), is also MIT and is a
**test-only** dependency — it is linked into the test target alone and ships in
no build, so the shipped binaries carry no third-party code.
