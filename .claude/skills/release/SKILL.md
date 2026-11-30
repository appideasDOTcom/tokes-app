---
name: release
description: Ship a Tokes release to Homebrew. Use when the operator says "release" (or "cut a release", "ship it", "publish"), or reports that they have pushed a version tag. First tells the operator exactly what to commit and tag; after they tag, runs the whole publish pipeline (wait for CI, sign, notarize, attach to the GitHub release, stamp the cask) with no further input.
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
     must not be tagged. Bump it the same way.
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

Run one command, in the background (it waits on CI and on Apple's notary
service — typically 10 to 15 minutes in total):

```sh
scripts/publish.sh > /tmp/tokes-publish.log 2>&1
```

It checks the tag, waits for the tag's CI run and requires it to pass, builds
from a pristine export of the tag, signs with the Developer ID identity in the
keychain, notarizes, replaces the release asset, rewrites the release notes
with the sha256, then downloads the published asset back and stamps
`Casks/tokes.rb` in the tap checkout. It needs no arguments: the tap path and
the notarization key come from `packaging/appstore/asc-credentials.env`.

macOS may show a keychain prompt for `codesign` — if the run stalls at the
signing step, that is the first thing to tell the operator.

**If it fails, read its message before doing anything.** Every refusal names
its cause, and none of them is fixed by retrying blindly:

- *no local tag / not on the remote / points at a different commit* — the
  operator's tag step is incomplete; tell them the exact command it printed.
- *the CI run did not pass* — nothing was published. Read the failing log
  (`gh run view <id> --log-failed`), fix it, and the release needs a new
  commit and a moved or new tag — the operator's call which.
- *release.sh --dist failed* — nothing was uploaded. The log tail is printed.
- *published asset does not match* — the upload happened but the download
  does not agree. Do not let the tap be pushed. Re-run once (CDN lag); if it
  persists, compare `gh release view v<version> --json assets` with the local
  zip.

It is safe to re-run after fixing the cause: every step replaces, none appends.

## Phase 3 — report, and the one thing left

When it succeeds, verify rather than trust the exit code:

- `gh release view v<version> -R appideasDOTcom/tokes-app --json assets,body`
  shows one zip whose `digest` is the sha256 in the tap's `Casks/tokes.rb`,
  and notes carrying the same value.
- `brew style <tap>/Casks/tokes.rb` is clean.

Then tell the operator, briefly: the release URL, that the cask is stamped,
and that **the one remaining step is theirs — commit and push the tap**
(`Casks/tokes.rb`).

After they say the tap is pushed, confirm what GitHub is serving — this is the
check that works on any Mac:

```sh
gh api repos/appideasDOTcom/homebrew-tap/contents/Casks/tokes.rb --jq .content \
  | base64 --decode | grep -E '^  (version|sha256)'
```

and compare it with the asset digest above. **Do not reach for `brew fetch` or
`brew info` as the check**: on Homebrew 7 they refuse a cask from a tap the
machine has not trusted ("Refusing to load cask … from untrusted tap"), which
reads like a broken cask and is not one. Only `install` / `reinstall` /
`upgrade` with the full `appideasDOTcom/tap/tokes` name grant that trust — and
`brew install --dry-run` grants it too, writing to the operator's
`~/.homebrew/trust.json`, so don't run that uninvited either.

The install command to give anyone is exactly
`brew install --cask appideasDOTcom/tap/tokes` — never a `brew tap` followed
by a short name.

## Three things the first release taught

- **Never stamp the real tap from a local zip.** `scripts/cask.sh --zip` is
  for previewing into a scratch directory. `publish.sh` rebuilds from the tag,
  and a rebuild never has the sha256 of an earlier local build — on 1.6.0 a
  preview stamp was committed and pushed, and the tap pointed at a checksum
  no published file had until it was pushed again.
- **Tell the operator to push the tap only after `publish.sh` has finished.**
  Between the tag's CI run and the upload, the release holds CI's ad-hoc zip.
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
