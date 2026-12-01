# How Tokes updates itself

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

The mechanism is ~400 lines in `Sources/Tokes/UpdateChecker.swift`, `UpdateInstaller.swift`
and `UpdateModel.swift` — there is no updater framework and still no third-party code in the
shipped app. `scripts/e2e-update.sh` proves it end to end against the published release.

How a release is named and published, and why the GitHub release *is* the update
feed, is [`RELEASING.md`](RELEASING.md).
