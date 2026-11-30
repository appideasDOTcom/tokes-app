# Releasing Tokes

Tokes ships one way: a Developer ID signed, notarized zip attached to a GitHub
release, installed through the company Homebrew tap.

```sh
brew install --cask appideasDOTcom/tap/tokes
```

**That one line is the whole install, and the full three-part name matters.**
Homebrew 7 refuses to load anything from a third-party tap it has not been
told to trust — but `install`, `reinstall` and `upgrade` treat a
fully-qualified `user/tap/name` argument as that instruction and record the
trust themselves (`Homebrew::Trust.trust_fully_qualified_items!`; measured on
7.0.18, 2026-11-30: a `--dry-run` install printed `Trusted cask
appideasdotcom/tap/tokes` and wrote it to `~/.homebrew/trust.json`). Two
things follow. Published instructions must never shorten the command to
`brew install tokes` after a `brew tap`. And `brew fetch` / `brew info` do
*not* grant trust — on a Mac that has never installed the cask they fail with
"Refusing to load cask … from untrusted tap", which is not a broken cask.

There is no Mac App Store build. It was retired on 2026-11-30; the reasoning
and what was removed are in `retired/app-store-2026-11-30.md`.

**From 1.6.1 the app updates itself**, and the GitHub release is its feed as
well as the cask's download — see *In-app updates* below before changing
anything about how a release is named or published.

## State of the pipeline (2026-11-30)

- **1.6.1 is the current release**: tag `v1.6.1`, a Developer ID signed and
  notarized zip on the GitHub release, the cask stamped with its sha256. It is
  the first build that updates itself (*In-app updates*, below). 1.6.0 was the
  first Homebrew release, earlier the same day.
- **CI takes no part in a release.** It only runs the tests; `publish.sh`
  creates the release itself. That branch (`gh release create --verify-tag`)
  ran for the first time on 1.6.1 and worked as written.
- **`scripts/e2e-update.sh` passed against the published 1.6.1 zip**
  (`PASS: 0.0.1 -> 1.6.1`). Its first run, seconds after the publish, failed
  on its own cross-check — an anonymous `curl` was still served GitHub's
  cached "latest is 1.6.0" while the app had already installed 1.6.1 — so the
  script now re-asks through that one-minute cache window before calling a
  mismatch a failure.
- `build-7` and `build-19` are leftover pre-releases from the old workflow,
  harmless (the updater never offers a pre-release);
  `gh release delete build-7 --cleanup-tag` removes one.

## Each release

The operator commits, tags and pushes; `scripts/publish.sh` does everything
else. (For an agent, the `release` skill in `.claude/skills/` is this
procedure with the checks around it.)

1. Set `CFBundleShortVersionString` in `scripts/Info.plist` (see *Version
   numbering* — release versions are even) and bump `CFBundleVersion`.
2. Optionally run the end-to-end smoke; it steals focus while it runs:

   ```sh
   scripts/e2e-smoke.sh                 # real status item -> popover -> close
   scripts/e2e-update.sh                # self-update against the LAST release
   ```

   Before the tag, `e2e-update.sh` can only prove the updater against the
   release that is already out. Run it again after step 4 — then it proves the
   release just published is one installed copies can take.

3. **Operator:** commit, push, then `git tag v<version> && git push origin
   v<version>`. Nothing happens on GitHub when the tag lands — CI has no tag
   trigger — and nobody creates the release by hand.
4. Run the rest:

   ```sh
   scripts/publish.sh
   ```

   It refuses unless the tag exists locally and on the remote at the same
   commit, and unless that version is not already published. Then it exports
   the tag to a scratch directory and runs the test suite there — a red suite
   stops the release before anything is signed. From that same **pristine
   export** (so a dirty or newer working tree never reaches the release) it
   builds, signs, notarizes and staples; creates the `v<version>` GitHub
   release with the zip attached and the sha256 in its notes; then downloads
   the published asset back and stamps `Casks/tokes.rb` in the tap from
   `packaging/homebrew/tokes.rb`. The tap path comes from `TOKES_TAP_DIR` in
   `packaging/appstore/asc-credentials.env`.
   `scripts/publish.sh --check` does the checks and the tests and stops.
   **Re-publishing a version is refused** unless `--force` is given: a rebuild
   has a new sha256, so the cask already in the tap stops matching until the
   tap is pushed again.
   **Edit the cask in the template, never in the tap**: the next stamp
   overwrites the tap's copy.
5. Run `scripts/e2e-update.sh`. It must end `PASS: 0.0.1 -> <version>` with
   the version just published: the in-app updater found, verified, installed
   and relaunched the new zip.
6. **Operator:** commit and push the tap.
7. Update `product.facts` and `docs/marketing-facts.md` if this release
   changes what copy may claim (`FOLLOW-UPS.md`).

## In-app updates

Since 1.6.1 a user never needs Homebrew, a Terminal or a download page to
update: *Settings → Updates → Check for Updates*, then *Install and Relaunch*.
Tokes also checks by itself at launch and daily (a Settings toggle turns that
off) and announces a newer version in the popover; it never installs without a
click. There is no Sparkle, no appcast and no extra signing key — the pieces
are `UpdateChecker.swift`, `UpdateInstaller.swift` and `UpdateModel.swift`.

**The feed is the GitHub release `publish.sh` already creates.** The app asks
`api.github.com/repos/appideasDOTcom/tokes-app/releases/latest`, anonymously.
GitHub's "latest" is the newest release that is neither a draft nor a
pre-release, which is why the leftover `build-N` pre-releases are never
offered. The app then requires all of:

| What | Why it matters to a release |
|---|---|
| tag `v<version>`, parsed as dotted digits | a tag that is not a version is "no update" |
| asset `Tokes-<version>.zip`, under this repo's `releases/download/` | the names `publish.sh` uses; pinned by `GitHubReleaseClientTests` |
| size and sha256 match what GitHub reports | transport check only |
| the `Tokes.app` inside satisfies `CodeSignature.releaseRequirement` | **the trust decision**: Apple-rooted Developer ID chain, team `636YZVZ34J`, bundle id `com.appideas.tokes`, notarized |
| the bundle's own version equals the tag's, and is newer than the running copy | no mislabeled zip, no downgrade |

Three consequences for whoever releases:

- **The moment `gh release create` returns, every installed copy can see the
  release** (within a day, or at once from the Settings button). There is no
  staging. `publish.sh`'s test gate is the only thing in front of it.
- **Notarized and stapled is required, not just preferred.** `notarized` in the
  requirement is satisfied offline by the stapled ticket. `release.sh --dist`
  staples and `cask.sh` refuses a zip that is not, so the pipeline cannot
  produce a release the updater rejects — a hand-uploaded zip can.
- **The team ID is compiled into every installed copy.** Renewing the
  Developer ID certificate under the same team changes nothing. Signing a
  release under a *different* team would strand every copy in the field: they
  would refuse it, correctly, forever. If that ever has to happen, ship one
  last release under the old team whose requirement accepts both.

**Homebrew and the updater do not fight.** The cask carries `auto_updates
true`, so `brew upgrade` skips Tokes unless given `--greedy`, and
`brew uninstall` still removes whatever version is in `/Applications`. The cask
is still stamped on every release: it is what a *new* install gets. Homebrew's
own record of the installed version goes stale after a self-update; that is
normal for every self-updating cask.

**1.6.0 has no updater.** Its users reach 1.6.1 the old way, once:
`brew upgrade --cask appideasDOTcom/tap/tokes`. The first update anyone takes
*through the app* is 1.6.1 -> 1.6.2.

**What an update needs on the user's Mac:** an account that can write to the
folder Tokes is in (true for an admin user and `/Applications`; a standard
user is told an administrator has to install it), and a copy not running from
Gatekeeper's read-only translocation mount (cask installs are not; the app
says so if it is).

`scripts/e2e-update.sh` is the proof, and it is cheap: it compiles the
production update code into a scratch bundle stamped 0.0.1, lets it update
itself from the real release, and then checks the result with `codesign`,
`spctl` and `pgrep` — tools that share nothing with the app. `--manual` instead
opens a real 0.0.1-stamped Tokes for a human to click through.

## Signing and notarization

```sh
scripts/release.sh           # ad-hoc signed: runs here, Gatekeeper-blocked elsewhere
scripts/release.sh --dist    # Developer ID signed, notarized, stapled
```

`--dist` takes no arguments and no secrets. The signing identity is discovered
in the login keychain (it must hold exactly one `Developer ID Application`
identity; `--sign` chooses when there are several). Notarization authenticates
with the App Store Connect API key in `packaging/appstore/asc-credentials.env`
— git-ignored, described by the `.example` beside it — or with
`ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_P8` in the environment, or with
`--notarize <notarytool-keychain-profile>`. The directory is still called
`appstore` because the key *is* an App Store Connect key; nothing else of the
App Store pipeline remains.

Signing happens only on this Mac. CI holds no certificate and no API key, and
does not need them.

**The Developer ID private key exists only where it was generated.** Keep the
exported `.p12` somewhere safe: losing the keychain without it means
revoke-and-reissue.

## Version numbering

Linux-kernel convention, applied at **both** the minor and patch level:

| Component | Even | Odd |
|---|---|---|
| Minor (`1.x.0`) | release line | development line |
| Patch (`1.4.x`) | RC / expected to go to production | testing only, never shipped |

So 1.4.0 and 1.4.2 are release candidates within the 1.4 line; 1.4.1 and 1.4.3
are test builds. Work toward the *next* release line happens at 1.5.x and lands
as 1.6.0. Never publish an odd number in either position.

**One exception, by the operator's decision (2026-11-30): 1.6.1 is published.**
It is the first build with the in-app updater, and the maintenance release
after it is 1.6.2 — which makes 1.6.1 -> 1.6.2 the first update taken through
the app, on a real released pair rather than a test build nobody else has. The
convention is otherwise unchanged; nothing in the scripts enforces it either
way.

`CFBundleVersion` is separate and monotonic across the whole app — it is never
reset when the marketing version changes. Nothing enforces that any more (App
Store Connect used to); keep it anyway, since it is what distinguishes two
builds of one marketing version.

## Architecture

The build is universal (`arm64` + `x86_64`). Apple is retiring Intel *app*
support, not universal binaries — Rosetta never touches a universal build. macOS
27 drops Intel Macs, but `LSMinimumSystemVersion` is 14.0 and Sonoma/Sequoia run
on plenty of 2017-2020 Intel hardware whose owners can never move past macOS 26.
Revisit when the deployment target passes 26. `--universal` is the default;
nothing disables it short of editing `build.sh`.

## Where builds live

The only published builds are the notarized zips on `v<version>` GitHub
releases, put there by `scripts/publish.sh`. CI publishes nothing — not a
release asset, not an Actions artifact. For a build of an arbitrary commit, run
`scripts/build.sh` (or `scripts/release.sh` for a zip) locally.
