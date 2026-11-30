# Follow-ups

Open items only. Each says what it is, why it is not done, and what "done"
looks like, so it can be picked up cold. Anything that closed has moved to
`retired/` or into the doc that describes current behaviour — this file is not
a history.

**Status, 2026-11-30:** repo is **1.5.0 / `CFBundleVersion` 7** — a
development-line version, not a release (`RELEASING.md`). The Mac App Store
build was retired today and distribution is Homebrew-only
(`retired/app-store-2026-11-30.md`); Claude has one credential source, Claude
Code's own sign-in (`CREDENTIALS.md`). Suite green at **347**, one
configuration.

---

## Before the first Homebrew release

- [ ] **Run `scripts/release.sh --dist` end to end.** It discovers the
      Developer ID identity (the login keychain holds exactly one, verified
      2026-11-30), signs with the hardened runtime, notarizes with the App
      Store Connect API key in `packaging/appstore/asc-credentials.env`, and
      staples. All of that was written and none of it has run: only the ad-hoc
      path and `scripts/cask.sh`'s refusals are tested. Two things to watch on
      the first run — whether the API key's role is allowed to notarize, and
      whether the hardened runtime breaks the `/usr/bin/security` or `gh`
      subprocesses (it should not; neither needs an entitlement). Done when
      `spctl` prints `source=Notarized Developer ID` and the notarized app
      shows live Claude data.

- [ ] **Decide where the notarized zip is built.** Either add the five CI
      secrets listed in `RELEASING.md` (then a tag push publishes a notarized
      zip by itself), or build locally and replace the asset after CI's run.
      The signing step in `build.yml` has never executed with secrets present.

- [ ] **Publish the cask.** The tap checkout has a `Casks/tokes.rb` carrying
      placeholder `version`/`sha256` and a header saying not to push it.
      `scripts/cask.sh --tap <dir>` stamps it from the published, notarized
      asset. Done when `brew install --cask appideasDOTcom/tap/tokes` works on
      a Mac that has never seen Tokes.

- [ ] **Pick the release version.** 1.5.0 is odd, so by `RELEASING.md` it is
      never published; the release would be 1.6.0. Operator's call whether the
      convention still stands.

- [ ] **Release notes must tell 1.4.x users two things** Tokes cannot do for
      them: remove the `SessionStart`/`Stop` hook entries from
      `~/.claude/settings.json` if they installed them, and delete
      `~/.claude/tokes-credentials.json`, which holds an OAuth token nothing
      reads any more. And anyone with the TestFlight / App Store build must
      delete `/Applications/Tokes.app` first — the cask will not overwrite it.
      *On the operator's Mac (checked 2026-11-30): no hook is installed; the
      credentials file exists, dated 2026-11-21; `/Applications/Tokes.app` is
      the App Store build.*

- [ ] **`product.facts` and `docs/marketing-facts.md` are behind this change.**
      The doc was updated in the same pass for the credential story, but its
      provenance line cannot name a commit that does not exist yet, and the
      channel contract was not touched. After the operator commits: move the
      provenance line to that SHA, bump `product.facts` (Claude connection is
      automatic; no App Store path, ever; Homebrew is the install path; the
      `availability_status` block), and message `appideas-designer` — a version
      bump alone is not notice (playbook §5). The designer should also hear
      that `assets.store_frames` no longer has a store to serve.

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

- [ ] **Does first launch still need to open Settings?** It was added when a
      fresh install had nothing to poll. Now a user with Claude Code signed in
      gets data with no setup, and the window that pops up contains nothing
      they need to do. It still earns its place when Claude Code is *not*
      signed in. Unchanged pending the operator's view.

- [ ] **The Settings window is taller than its content.** The Claude section
      lost its picker and per-source controls, but the form is still framed at
      460x620 because the Copilot section needs the room when it is fully
      open. With Copilot off there is visible slack at the bottom.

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

**Call `get_contract` rather than trusting this line.** As of 2026-11-02:
`assets.app_icon` v2 (designer), `build.app_icon` v3 (ours),
`assets.store_frames` (designer), `product.facts` v2 (ours). `product.facts` is
known stale as of 2026-11-30 — see above. The icon contracts are unaffected:
the icon pipeline did not change.
