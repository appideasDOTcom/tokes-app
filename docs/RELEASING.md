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

## State of the pipeline (2026-11-30)

- **1.6.0 is released**: tag `v1.6.0`, a Developer ID signed and notarized zip
  on the GitHub release, the cask in the tap carrying its sha256.
- **CI no longer takes part in a release.** For 1.6.0 the workflow still built
  an ad-hoc zip on the tag and `publish.sh` waited for it and replaced it. That
  was removed afterwards: CI now only runs the tests, and `publish.sh` creates
  the release itself. Its checks, its refusal to re-publish and its test gate
  have been run (`--check`, against `v1.6.0`); **its create-the-release branch
  has not, and first runs for real on the next release.**
- `build-7` is a leftover pre-release from the old workflow, harmless;
  `gh release delete build-7 --cleanup-tag` removes it.

## Each release

The operator commits, tags and pushes; `scripts/publish.sh` does everything
else. (For an agent, the `release` skill in `.claude/skills/` is this
procedure with the checks around it.)

1. Set `CFBundleShortVersionString` in `scripts/Info.plist` (see *Version
   numbering* — release versions are even) and bump `CFBundleVersion`.
2. Optionally run the end-to-end smoke; it steals focus while it runs:

   ```sh
   scripts/e2e-smoke.sh                 # real status item -> popover -> close
   ```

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
5. **Operator:** commit and push the tap.
6. Update `product.facts` and `docs/marketing-facts.md` if this release
   changes what copy may claim (`FOLLOW-UPS.md`).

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
