# Follow-ups

Open items only. Each says what it is, why it is not done, and what "done"
looks like, so it can be picked up cold. Anything that closed has moved to
`retired/` or into the doc that describes current behaviour — this file is not
a history.

**Status, 2026-11-30:** **1.6.0 / `CFBundleVersion` 8 is released** — tagged,
notarized, and attached to the GitHub release by `scripts/publish.sh`. The Mac App Store
build was retired today and distribution is Homebrew-only
(`retired/app-store-2026-11-30.md`); Claude has one credential source, Claude
Code's own sign-in (`CREDENTIALS.md`). Suite green at **347**, one
configuration.

**1.6.1 / `CFBundleVersion` 9 is released (2026-11-30, tag `v1.6.1` at
`7a45af5`)** — the in-app updater: Settings → Updates, the launch-and-daily
check, Install and Relaunch (`RELEASING.md`, *In-app updates*). Published by
`scripts/publish.sh`, whose create-the-release branch ran for the first time
and worked; `scripts/e2e-update.sh` then passed `0.0.1 -> 1.6.1` against the
published zip. By the operator's decision 1.6.1 was published as itself, an
exception to the even/odd rule; a small maintenance release follows as 1.6.2.
Suite green at **433** (347 at 1.6.0); a mutation pass over the updater's
checks left no survivor (51 of 51 turned a test red).

**1.6.2 / `CFBundleVersion` 10 is released (2026-11-30, tag `v1.6.2` at
`c0faa79`), the maintenance release:** opening the popover (hover or click) no longer
polls; only the refresh button and *Refresh Now* poll off schedule. Its other
job is the first real-world run of the in-app updater (1.6.1 -> 1.6.2, below).
Suite green at **432** (three `refreshIfStale` tests deleted with it, two
added); `scripts/mutation-pass.py popover-refresh` 5 of 5 red.

---

## The in-app updater (1.6.1)

- [ ] **Nobody has yet pressed the real buttons in a real window.** The
      update code path is proven end to end (`e2e-update.sh`), the buttons are
      proven to call it (`UpdateViewTests`, through ViewInspector), and the
      real app binary is proven to find an update at launch (debug log, a
      0.0.1-stamped build). What no automated run did is click *Check for
      Updates* and *Install and Relaunch* in the live Settings window — that
      needs Accessibility permission the agent's shell does not have.
      `scripts/e2e-update.sh --manual` opens a real Tokes stamped 0.0.1 for
      exactly this; it takes a minute. Done when the operator has watched it
      restart as the published version.

- [ ] **1.6.1 -> 1.6.2 is the first update anyone takes through the app.**
      Until 1.6.2 exists, the only "newer release" a real 1.6.1 can meet is
      none. When 1.6.2 is published, update the operator's own installed
      1.6.1 from Settings before telling anyone else to, and confirm two
      things the scratch-directory e2e cannot: the swap works in
      `/Applications` on a Homebrew-installed, quarantined bundle, and
      *Launch at login* still points at the app afterwards.
      Then confirm 1.6.2's own fix in the real app, which no agent shell can
      (no Accessibility permission to hover): `defaults write
      ~/Library/Preferences/com.appideas.tokes debugLogging -bool true`, relaunch,
      hover and click the item a dozen times over a couple of minutes, and read
      `/tmp/tokes-debug.log` — every `showing popover` line, and a `polling`
      line only at the refresh interval (plus one per refresh-button press).
      Delete the key afterwards by that same explicit path.

- [ ] **A standard (non-admin) user cannot self-update a copy in
      `/Applications`.** They are told an administrator must install it, which
      is true but is not "no difficulty". The honest fix is an authorization
      prompt for the swap; not built, because Homebrew itself needs an admin
      account to have installed the cask there in the first place. Revisit if
      anyone reports it.

- [ ] **The installer holds the whole zip in memory** (`session.data`), fine
      at 2.6 MB and capped at 200 MB. If the app ever grows, switch to a
      download task and a streamed digest.

## After the first Homebrew release

- [ ] **Confirm a real install on a Mac that has never seen Tokes**:
      `brew install --cask appideasDOTcom/tap/tokes`. Proven on the operator's
      Mac (2026-11-30): `brew fetch` downloads the published zip and its
      checksum passes, a `--dry-run` install resolves, and the zip is
      notarized. Not done: an actual install and first launch from
      `/Applications`.

## Operator-only cleanup (web UI, not scriptable from here)

- [ ] **The two App Store certificates** (Apple Distribution, 3rd Party Mac
      Developer Installer) and `packaging/appstore/embedded.provisionprofile`
      are unused. Revoking is optional; the Developer ID certificate is the
      one that matters now, and its private key exists only in this keychain —
      export a `.p12` backup.

## Waiting on someone else

- [ ] **Anthropic outreach — sent 2026-08-20, no reply.**
      `.private/anthropic-permission-request.md` asks for a sanctioned
      authentication method for read-only usage display. Until something comes
      back, reading Claude Code's sign-in is unsanctioned
      (`CREDENTIALS.md`, *Where this stands with Anthropic*) and its one real
      limitation stands: an expired sign-in stays expired until the user's
      next Claude Code prompt.

      Do **not** revive Tokes-does-its-own-Claude-OAuth while waiting; the
      policy forbids it independently of whether it works.

## Product observations (not defects, not scheduled)

- [ ] **The Copilot toggle says "premium requests" on the AI-credits meter.**
      `SettingsView`'s toggle reads "Also monitor Copilot premium requests",
      while the popover row on the current meter says "Copilot Credits" /
      "N of 1,500 AI credits used". Found while re-rendering the landing-page
      captures (2026-11-30); it is in `settings-github-signin-*.png`. Something
      like "Also monitor GitHub Copilot" fits both meters. It's a string change
      that would need its tests and a capture re-run, so it waits for the
      operator.

- [ ] **Does first launch still need to open Settings?** It was added when a
      fresh install had nothing to poll. Now a user with Claude Code signed in
      gets data with no setup, and the window that pops up contains nothing
      they need to do. It still earns its place when Claude Code is *not*
      signed in. Unchanged pending the operator's view.

- [ ] **The Settings window is taller than its content.** The Claude section
      lost its picker and per-source controls, but the form is still framed at
      460x620 because the Copilot section needs the room when it is fully
      open. With Copilot off there is visible slack at the bottom. *(1.6.1 used that slack
      up: the Updates section is first in the form — at the bottom its Install
      button was below the fold — and with Copilot off the last Behavior row,
      Launch at login, now sits on the fold and needs a nudge of scroll; while
      an update is on offer the section is two rows taller still. Making the
      form ~40pt taller would fit the idle state. Not done here for the same
      reason as the rest of this item: 460x620 is written into the designer's
      capture harness and the `visual-verify` skill.)*

- [ ] **Copilot copy still says "premium requests" in two places that can now
      contradict the row they describe.** GitHub replaced premium requests with
      AI credits on 2026-06-01, and `GitHubBillingFetcher.limit` labels the row
      **`Copilot Credits`** when the account is on the new meter — while the
      Settings toggle reads `Also monitor Copilot premium requests` and
      `MenuBarLabel.copilot.displayName` reads `Copilot Premium`. So a user on
      AI credits sees both vocabularies at once. It was held back only because
      the string was asserted in the App Store review notes and depicted in the
      store frames; with the store build retired (2026-11-30) nothing blocks
      fixing it. The series id `copilot_premium` must **not** change with it — it is what keeps
      history continuous across a meter migration.

- [ ] **The menu bar bars under-report every value by 15.6 percentage points.**
      Found 2026-08-20 while rendering store-frame material at 12×
      magnification, by `appideas-designer`; the arithmetic is ours. `makeIcon`
      draws a 5pt-wide fill with a 2.5pt corner radius — the radius is exactly
      half the width, so the top cap is a full semicircle and the eye reads the
      level where the shape is still full width, at `h - 2.5` rather than `h`.
      On a 16pt track that is a constant `perceived% = pct - 15.625`. Three
      regimes: below 18.75% the `max(3, …)` floor makes every value draw
      identical pixels; between 18.75% and 31.25% the fill is shorter than its
      own cap diameter and has no readable level; above that it reads 15.6
      points low. Verified against an independent measurement: 41% was read off
      a render as "about 25%", and the formula gives 25.4%.
      It was held back so the App Store frames composed against the old
      geometry stayed valid; that reason went with the store build
      (2026-11-30). The honest fix is drawing the fill's cap flat, or insetting
      the track so the readable range matches the value range.

## Housekeeping

- [ ] **`packaging/appstore/` and `build/appstore/states/` are misnamed now.**
      What is left there is the notarization credentials file, a dead
      provisioning profile, and the state-render harness the designer and the
      `visual-verify` skill use. Not renamed because the designer's pipeline
      reads those paths and the credentials path is in `.gitignore`; rename
      all three together, with the designer, or not at all.
- [ ] **`docs/.private/APP-STORE-SUBMISSION.md`** is a retired runbook that is
      git-ignored, so it could only be marked, not archived.
- [ ] **Two orphan sandbox containers** —
      `~/Library/Containers/com.appideas.tokes.{sandboxprobe,powerboxprobe}` from
      verification harnesses, plus `com.appideas.tokes` itself once the App
      Store build is deleted. `containermanagerd` protects them from `rm` even
      as the owner; deletable from Finder. Harmless — but while the
      `com.appideas.tokes` container exists, `defaults … com.appideas.tokes`
      keeps resolving to it instead of the real preferences (`CLAUDE.md`).

## Channel contracts

**Call `get_contract` rather than trusting this line.** As of 2026-11-30:
`assets.app_icon` v2 (designer), `build.app_icon` v3 (ours),
`assets.store_frames` (designer — it no longer has a store to serve; the
designer was told with the v3 notice), `product.facts` **v5** (ours: rewritten
at the 1.6.1 release for Homebrew-only, Claude Code sign-in, the in-app updater
and the host list; v4 for 1.6.2; v5 for corrections from the /tokes/ v3 claim
check: size, what is transmitted, allowance wording, chart windows). The icon contracts are unaffected: the icon pipeline
did not change.
