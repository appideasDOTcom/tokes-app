---
name: release
description: Ship a Tokes release to Homebrew. Use when the operator says "release" (or "cut a release", "ship it", "publish"), or reports that they have pushed a version tag. First tells the operator exactly what to commit and tag; after they tag, runs the whole publish pipeline (test, sign, notarize, create the GitHub release, stamp the cask) with no further input.
---

# Releasing Tokes

The division of labour is fixed and is the point of this skill:

- **The operator** commits, tags and pushes. Nothing else.
- **You** do everything else, without asking them to paste, look up or type
  anything. Never run `git commit`, `git push` or `git tag` yourself, in this
  repo or in the tap.

`docs/RELEASING.md` is the reference for how the pipeline works and why. This
file is only the procedure.

## Phase 1 — the operator said "release"

Work out what to tag and say it in one short message. Check, in this order:

1. **Which version.** Read `CFBundleShortVersionString` and `CFBundleVersion`
   from `scripts/Info.plist`, and the published tags with
   `gh release list -R appideasDOTcom/tokes-app`.
   - If that version is **already published** (a `v<version>` release exists),
     the plist needs bumping. Pick the next version by the even/odd convention
     in `docs/RELEASING.md` — both the minor and the patch of a release are
     even, so after `1.6.0` a fix is `1.6.2` and the next feature line is
     `1.8.0` — and increment `CFBundleVersion` by one. Edit the plist yourself;
     say which you chose and why, so the operator can overrule it.
   - If the version is odd in either position, it is a development version and
     must not be tagged. Bump it the same way. **One exception, already
     decided: 1.6.1.** The operator ruled on 2026-11-30 that 1.6.1 — the first
     build with the in-app updater — is published as itself, with the
     maintenance release after it as 1.6.2. Do not bump 1.6.1 to 1.6.2; tag
     it. The exception is that one version, not a change to the convention.
2. **Tests.** Run `scripts/test.sh`. Do not ask for a tag on a red suite.
3. **Docs that name the version.** `docs/FOLLOW-UPS.md` (status line) and
   `docs/marketing-facts.md` (provenance line) — bring them up to date in the
   same pass, so the tag carries them.
4. **Anything uncommitted**, including what you just changed: `git status --short`.

Then tell the operator exactly this, with the real values filled in:

> Commit and push what's in the tree, then:
> `git tag v<version> && git push origin v<version>`
> Tell me when the tag is pushed.

Mention the branch they are on if it is not the one they usually release from.
Do not start phase 2 until they say the tag is pushed.

## Phase 2 — the operator said the tag is pushed

Run one command, in the background (a universal build plus Apple's notary
service — typically 5 to 10 minutes):

```sh
scripts/publish.sh > /tmp/tokes-publish.log 2>&1
```

It checks the tag (local, on the remote, same commit, not already published),
exports it to a scratch directory, runs the test suite there, builds from that
same export, signs with the Developer ID identity in the keychain, notarizes,
creates the `v<version>` GitHub release with the zip and its sha256 in the
notes, then downloads the published asset back and stamps `Casks/tokes.rb` in
the tap checkout. It needs no arguments: the tap path and the notarization key
come from `packaging/appstore/asc-credentials.env`.

**CI is not part of this.** It runs the tests on branch pushes and pull
requests and nothing else; no workflow fires on the tag and nothing on GitHub
creates the release. Do not wait for a run, and do not create the release by
hand — `publish.sh` does it.

`scripts/publish.sh --check` runs the tag checks and the test gate and stops,
publishing nothing. Use it when you want to know a tag is good before
committing ten minutes to it.

macOS may show a keychain prompt for `codesign` — if the run stalls at the
signing step, that is the first thing to tell the operator.

**If it fails, read its message before doing anything.** Every refusal names
its cause, and none of them is fixed by retrying blindly:

- *no local tag / not on the remote / points at a different commit* — the
  operator's tag step is incomplete; tell them the exact command it printed.
- *already published* — that version is out. Re-publishing it changes the
  sha256 under a cask that is already pushed, so the answer is almost always a
  new version, not `--force`. Use `--force` only when the operator has asked
  to replace a release, and tell them the tap must be pushed again afterwards.
- *the test suite failed* — nothing was built. The failing tests are printed.
  Fix them; the release then needs a new commit and a moved or new tag — the
  operator's call which.
- *release.sh --dist failed* — nothing was uploaded. The log tail is printed.
- *published asset does not match* — the release was created but the download
  does not agree. Do not let the tap be pushed. Check
  `gh release view v<version> --json assets` against the local zip; if the
  asset is right and only the download lagged, `scripts/cask.sh --tap <dir>`
  alone finishes the job.

## Phase 3 — report, and the one thing left

When it succeeds, verify rather than trust the exit code:

- `gh release view v<version> -R appideasDOTcom/tokes-app --json assets,body`
  shows one zip whose `digest` is the sha256 in the tap's `Casks/tokes.rb`,
  and notes carrying the same value.
- `brew style <tap>/Casks/tokes.rb` is clean.

- **`scripts/e2e-update.sh` passes and names this version** (`PASS: 0.0.1 ->
  <version>`). From 1.6.1 on, the GitHub release is not only what Homebrew
  downloads: it is the feed every installed copy updates itself from, live
  from the moment `publish.sh` creates it. This run is the proof that the zip
  just published is one the in-app updater will find, verify and install. It
  takes no focus and clicks nothing; for a few seconds a second Tokes appears
  in the menu bar. If it fails, say so before anything else — installed copies
  are being offered a release they cannot install.

  Run it once, after `publish.sh` has returned. It re-asks GitHub through the
  one-minute window in which an anonymous client can still be told the
  previous release is latest (that cached answer failed the first 1.6.1 run
  although the update had worked), so a pass can take up to ~90 s longer than
  usual; a real mismatch still fails.
- If the release changed anything the updater code touches, the mutation set
  should still be current: `scripts/mutation-pass.py updater --check`
  (seconds; the `red-verify` skill explains the rest).

Then tell the operator, briefly: the release URL, that the cask is stamped,
and that **the one remaining step is theirs — commit and push the tap**
(`Casks/tokes.rb`).

**Also tell them how their own installed copy will meet the release.** Read
`defaults read ~/Library/Preferences/com.appideas.tokes lastUpdateCheckAttempt`
against `date +%s`: if their running Tokes last checked *before* `publish.sh`
created the release (on 1.6.2 it had, 27 minutes before), its schedule (launch,
daily, never twice within an hour) will not find the update for up to a day.
Say "Settings -> Updates -> Check for Updates", not "it will appear". Their
copy updating itself is the one real-world updater test no script can run
(Homebrew-installed, quarantined, in `/Applications`; `docs/FOLLOW-UPS.md`).
Don't delete those keys afterwards — they are the installed copy's.

The paperwork below is part of the release, not a follow-up: on 1.6.2 it was
`product.facts` -> v4 (`current_release`, a `v<N>_changes_for_consumers` list
when behaviour changed), one message to `appideas-designer`, the provenance
line in `docs/marketing-facts.md` moved from "working tree" to the tag's
commit, the FOLLOW-UPS status line moved from "not yet tagged" to released,
and the channel cursor memory updated to the id `send_message` returned.

After they say the tap is pushed, confirm what GitHub is serving — this is the
check that works on any Mac:

```sh
gh api repos/appideasDOTcom/homebrew-tap/contents/Casks/tokes.rb --jq .content \
  | base64 --decode | grep -E '^  (version|sha256)'
```

and compare it with the asset digest above.

**"Is it immediate?" - on GitHub, yes; on the operator's Mac, not until
Homebrew refreshes its copy of the tap.** Right after the 1.6.1 tap push the
contents API served 1.6.1 while `$(brew --repository appideasDOTcom/tap)`
still held 1.6.0, and `brew upgrade` refreshes taps only on its own schedule.
The command to give is therefore:

```sh
brew update && brew upgrade --cask appideasDOTcom/tap/tokes
```

That applies while the installed cask predates `auto_updates` (1.6.0). A copy
installed from the 1.6.1 cask or later is skipped by `brew upgrade` unless
`--greedy` is given - it is expected to update from Settings instead, and
saying "run brew upgrade" to someone on 1.6.1+ will look like nothing
happened.

**Do not reach for `brew fetch` or
`brew info` as the check**: on Homebrew 7 they refuse a cask from a tap the
machine has not trusted ("Refusing to load cask … from untrusted tap"), which
reads like a broken cask and is not one. Only `install` / `reinstall` /
`upgrade` with the full `appideasDOTcom/tap/tokes` name grant that trust — and
`brew install --dry-run` grants it too, writing to the operator's
`~/.homebrew/trust.json`, so don't run that uninvited either.

The install command to give anyone is exactly
`brew install --cask appideasDOTcom/tap/tokes` — never a `brew tap` followed
by a short name.

## What a release must be for installed copies to see it

The updater (`GitHubReleaseClient`) asks GitHub for the repository's *latest*
release and accepts exactly what `publish.sh` produces: a final (not draft,
not pre-release) release tagged `v<version>`, with an asset named
`Tokes-<version>.zip` holding a `Tokes.app` that is Developer ID signed by
team `636YZVZ34J`, notarized **and stapled**, whose own version is
`<version>`. `GitHubReleaseClientTests` pins the three names against
`publish.sh` and the cask template. So:

- Never hand-make a release, rename the asset, or mark a real release as a
  pre-release — installed copies would not be offered it, silently.
- Never publish a version **lower** than one already out: copies on the higher
  one will (correctly) call themselves up to date and refuse it.
- A release cannot be recalled from copies that already installed it. The fix
  for a bad release is a higher version, not deleting the release.

## Three things the first release taught

- **Never stamp the real tap from a local zip.** `scripts/cask.sh --zip` is
  for previewing into a scratch directory. `publish.sh` rebuilds from the tag,
  and a rebuild never has the sha256 of an earlier local build — on 1.6.0 a
  preview stamp was committed and pushed, and the tap pointed at a checksum
  no published file had until it was pushed again.
- **Tell the operator to push the tap only after `publish.sh` has finished.**
  Until then the cask in their checkout is the previous version's.
- **Nothing on GitHub rewrites a release any more.** CI used to attach an
  ad-hoc zip on every tag and a `build-<run>` pre-release on every `main`
  push, which is why 1.6.0's publish had to wait for a run and overwrite its
  zip. CI is tests-only now, so merging, re-running a workflow, or re-pushing a
  tag leaves a published release alone. The one thing that can still change a
  published zip is `publish.sh --force`.
- **The scripts that build the release are the tag's own**, because the build
  runs in a `git archive` export. A fix to `release.sh` or `build.sh` made
  after tagging does not apply until it is committed and the tag moves.
  (`publish.sh` and `cask.sh` themselves run from the working tree.)

Finally, the paperwork that outlives the release, in the same pass:

- If this release changed a documented feature, a credential path, or which
  install paths work, `docs/marketing-facts.md`'s provenance line moves to the
  tagged commit and the `product.facts` channel contract is bumped, with a
  message to `appideas-designer` (`CLAUDE.md`, *Working with the rest of the
  team*). A version bump alone is not notice.
- Close or update the release items in `docs/FOLLOW-UPS.md`.

Those edits are uncommitted changes for the operator's next commit; say so.
