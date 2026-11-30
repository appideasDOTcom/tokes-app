# Releasing Tokes

Tokes ships one way: a Developer ID signed, notarized zip attached to a GitHub
release, installed through the company Homebrew tap.

```sh
brew install --cask appideasDOTcom/tap/tokes
```

There is no Mac App Store build. It was retired on 2026-11-30; the reasoning
and what was removed are in `retired/app-store-2026-11-30.md`.

## State of the pipeline (2026-11-30)

Read this before assuming any of it has run.

- **`scripts/release.sh --dist` works.** Run for 1.6.0 on 2026-11-30: the
  Developer ID identity was discovered, Apple's notary service returned
  `Accepted`, the ticket stapled, and `spctl` reported
  `source=Notarized Developer ID`. The notarized app was then launched and
  recorded a live Claude sample — so the hardened runtime does not break the
  `/usr/bin/security` read.
- **No notarized release is published yet.** `v1.0.0`, `v1.2.0` and `v1.4.2`
  are ad-hoc signed (v1.4.2 has no zip at all), so `brew install` does not
  work until 1.6.0 is tagged, its notarized zip is attached, and the tap is
  pushed.
- **The tap checkout's `Casks/tokes.rb` is stamped for 1.6.0 from the local
  zip**, not from a published asset. It is correct only if that exact zip is
  the one attached to the release; re-run `scripts/cask.sh --tap <dir>`
  without `--zip` after publishing to stamp from what is really there.
- **CI signs only when its five secrets exist**, and they are not set. Until
  they are, a tag publishes an ad-hoc zip — which `scripts/cask.sh` refuses —
  and the notarized one has to replace it by hand (below). The signing step
  in `build.yml` has never executed.

## Each release

1. Set `CFBundleShortVersionString` in `scripts/Info.plist` (see *Version
   numbering* — release versions are even).
2. Run the end-to-end smoke once, deliberately; it steals focus while it runs:

   ```sh
   scripts/e2e-smoke.sh                 # real status item -> popover -> close
   ```

3. Commit, tag `v<version>`, push the tag. `.github/workflows/build.yml` runs
   the tests, builds the zip, and publishes it to the `v<version>` release
   with its sha256 in the notes.
   **Don't create the release by hand first.** The workflow reuses an existing
   release and replaces its assets (`gh release upload --clobber`), but v1.4.2
   was created manually before the old workflow ran, which failed on "already
   exists" and left that release with no zip.
4. Stamp the cask from the published asset and push the tap:

   ```sh
   scripts/cask.sh --tap /path/to/homebrew-tap      # or TOKES_TAP_DIR=...
   ```

   It downloads the zip from the URL the cask will carry — so the sha256 is of
   the bytes `brew` will fetch, not of a local build — checks that it is
   notarized and stapled and holds the version in `Info.plist`, then writes
   `Casks/tokes.rb` from `packaging/homebrew/tokes.rb`. It does not commit.
   **Edit the cask in the template, never in the tap**: the next stamp
   overwrites the tap's copy.
5. Update `product.facts` and `docs/marketing-facts.md` if this release is the
   one that makes an install path start working (`FOLLOW-UPS.md`).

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

Without them — and always on `develop` and pull requests — CI builds ad-hoc.
The release notes say which kind a build is. If the secrets are never added,
the alternative is to run `scripts/release.sh --dist` locally *after* the tag's
CI run has finished and replace the asset with
`gh release upload v<version> build/Tokes-<version>.zip --clobber`; uploading
before CI finishes loses, because CI clobbers the asset with its own.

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
