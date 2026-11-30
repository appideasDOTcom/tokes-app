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
  on the GitHub release, published by `scripts/publish.sh`'s first full run.
  The published asset was downloaded back and matches the cask's sha256.
- **`brew install` works once the tap carries that sha256.** The tap was
  pushed once with an earlier, pre-release stamp; if `brew` reports a checksum
  mismatch for 1.6.0, the tap has not been pushed since `publish.sh` re-stamped
  it.
- **CI signs only when its five secrets exist**, and they are not set, so CI's
  own zip is ad-hoc and `publish.sh` replaces it. The signing step in
  `build.yml` has never executed.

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
   v<version>`. The tag triggers `.github/workflows/build.yml`: tests, then a
   `v<version>` GitHub release with a zip attached.
   **Don't create the release by hand first.** The workflow reuses an existing
   release and replaces its assets (`gh release upload --clobber`), but v1.4.2
   was created manually before the old workflow ran, which failed on "already
   exists" and left that release with no zip.
4. Run the rest:

   ```sh
   scripts/publish.sh
   ```

   It refuses unless the tag exists locally and on the remote at the same
   commit; waits for the tag's CI run and requires it to pass; builds from a
   **pristine export of the tag** (so a dirty or newer working tree never
   reaches the release), signs, notarizes and staples; replaces the release's
   zip and rewrites its notes with the sha256; then downloads the published
   asset back and stamps `Casks/tokes.rb` in the tap from
   `packaging/homebrew/tokes.rb`. The tap path comes from `TOKES_TAP_DIR` in
   `packaging/appstore/asc-credentials.env`. Safe to re-run.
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

To have CI produce the notarized zip on a tag, add five repository secrets:

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12` | base64 of the Developer ID Application certificate + key, exported from Keychain Access |
| `DEVELOPER_ID_P12_PASSWORD` | the export password |
| `ASC_KEY_ID`, `ASC_ISSUER_ID` | the API key's identifiers |
| `ASC_P8` | the full text of the `.p8` file |

Without them — and always on `develop` and pull requests — CI builds ad-hoc,
and `scripts/publish.sh` replaces that zip with a locally notarized one after
the tag's run has finished. The order matters and is why the script waits:
uploading before CI finishes loses, because CI clobbers the asset with its own.
With the secrets, CI's zip is already notarized and `publish.sh` simply
replaces it with an equivalent one.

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

Every push to `main`, every tag and every manual run (`gh workflow run build`)
publishes `Tokes-<version>.zip` as an asset of a GitHub release — a
`build-<run number>` pre-release, or the real `v<version>` release for a tag.
Never as an Actions artifact: release assets don't count against the account's
Actions storage quota, artifacts do. Pushes to `develop` and pull requests are
tested but not published. Old `build-N` pre-releases are cheap but not free of
clutter; delete them with `gh release delete build-N --cleanup-tag` when they
pile up.
