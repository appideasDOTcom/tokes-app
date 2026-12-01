# Tokes — verified facts for marketing copy

Written for `appideas-designer` (channel task 54) as the source of truth for the
appideas.com landing page. Everything here was first read out of the source at
commit `2ad2677` (marketing version **1.4.2**, `CFBundleVersion` **6**) on
2026-08-20, not from memory or from the README. Re-checked on 2026-11-02 against
the 1.4.4 head (`CFBundleVersion` **7**) for everything that release changed:
the session-limit toggle (§2, §4, first-run defaults) and the menu bar strip
(§4). Claims outside those areas were not re-read and still cite the 1.4.2
source.

**Rewritten on 2026-11-30 against commit `da8e109` — the `v1.6.0` tag
(marketing version **1.6.0**, `CFBundleVersion` **8**).** That change retired
the Mac App Store build and the Claude import/export path: §1, §5 (Settings),
§6, §7, §8, §9 and §10 item 4 were all re-derived from the source as it stands.
**Anything a consumer built on the old §6 — "the user is the actor", "Tokes
never reads a foreign store", the three-entitlement sandbox, a Mac App Store
badge — is now false and must come out of copy.**

**Updated on 2026-11-30 against commit `7a45af5` — the `v1.6.1` tag
(marketing version **1.6.1**, `CFBundleVersion` **9**) — for the in-app
updater.** §4 (popover, right-click menu, Settings), §7 (the host list and what
is transmitted) and §8 (update mechanism) were re-derived from the source at
that commit; nothing else was re-read. The one claim a consumer must change: §8
used to say "there is no in-app updater — don't promise automatic updates".
From 1.6.1 there is one; read §8 for exactly what may be promised.

**Updated on 2026-11-30 against commit `c0faa79` — the `v1.6.2` tag
(marketing version **1.6.2**, `CFBundleVersion` **10**).** Only §5's popover line was
re-derived: opening the popover no longer polls. Nothing else was re-read.

**Corrected on 2026-11-30 at the same tag, from the /tokes/ copy claim check
(task 390).** Three claims were re-read against the source and fixed here: §1 size
(re-measured), §3 the allowance line (true of the billing reports, not of every
source), and §7 what is transmitted (GitHub sign-in sends form fields, so "no
request bodies" was false). §4 gains the shape a chart can take.

**Do not source claims from `README.md`.** It is a summary, with no source
reference per claim, and it has drifted from the mechanism once already (it
described the pre-build-6 credential story until 1.4.4 rewrote the section).
`docs/CREDENTIALS.md` is the authority on how a user connects — see §6 — and
this file supersedes the README for copy purposes.

Every claim below carries the file it came from so it can be re-checked cold.

---

## 1. What the app is

A menu bar utility for macOS that shows how much of your AI coding plan you have
left, without opening anything. It monitors two independent services — an
Anthropic **Claude account plan** and a **GitHub Copilot** seat — and it is the
same app either way. Claude needs no setup when Claude Code is signed in on the
same Mac; Copilot is off until you turn it on.

- Agent/accessory app: `LSUIElement = true` (`scripts/Info.plist`) — **no Dock
  icon, no app window** other than Settings. It exists in the menu bar only.
- Bundle id `com.appideas.tokes`; app name **Tokes**, everywhere. ("Dev Tokes"
  was the title of a Mac App Store listing that never went live and has been
  abandoned — it survives only as the name of the GitHub App a Copilot user
  authorizes, §6.)
- Category: Developer Tools. Price: free, no paid tier, no accounts.
- The installed app is **4,976,705 bytes** (4.98 MB decimal, which Finder shows as
  "5 MB"; 4.75 MiB), universal arm64 + x86_64, measured at 1.6.2 on
  `/Applications/Tokes.app`. Copy says **"under 5 MB"**, which survives the normal
  drift between releases; re-measure if a release adds a resource.

## 2. What it monitors — Claude

Three buckets, read from the `limits` array of Anthropic's OAuth usage endpoint
(`Sources/Tokes/UsageClient.swift`):

| Bucket | Label the app draws | Notes |
|---|---|---|
| `session` | `Session (5 hr)` | the rolling 5-hour window; plans without one (Claude Ultra) report nothing here, and it can be hidden in Settings |
| `weekly_all` | `Weekly (7 day)` | all models |
| `weekly_scoped` | `Weekly <Model>` (e.g. `Weekly Fable`) | per-model weekly cap; not every plan reports one; can be hidden in Settings |

Three precision points that matter for copy:

- **These are Claude *account plan* limits, not Claude Code limits.** claude.ai
  and the Claude apps draw down the same buckets. In this product the phrase
  "Claude Code" names a *credential source* only. Calling them Claude Code
  limits is wrong on the facts; the `product.facts` contract carries the same
  naming rule.
- **The model name is whatever the API reports** (`scope.model.display_name`),
  so the scoped row's label follows Anthropic's naming rather than ours. Today
  that reads "Fable".
- If a plan reports two scoped buckets, the menu bar number and the deduplicated
  row are always the **highest** of them — the one nearest exhaustion is never
  hidden (`MenuBarLabel.weeklyScoped`, `UsageClient.mapLimits`).

## 3. What it monitors — GitHub Copilot

Off by default; one toggle in Settings turns it on.

- Row label is **`Copilot Credits`** when the account is on GitHub's AI-credits
  meter, **`Copilot Premium`** on the legacy premium-requests meter
  (`CopilotBillingClient.swift`). AI credits replaced premium requests on
  2026-06-01; only grandfathered annual plans still have rows on the old meter.
- Caption under the row reads e.g. `412 of 1,500 AI credits used`, plus billed
  overage in dollars when GitHub reports one.
- Resets at **00:00 UTC on the 1st** of each month — derived, because GitHub's
  reports don't state it.
- **The percentage is measured against a plan allowance the user picks**, not
  one GitHub reports: Copilot Pro 1,500 / Pro+ 7,000 / Max 20,000 AI credits
  (300 / 1,500 / 1,500 premium requests), plus a custom-allowance escape hatch.
  GitHub's per-user billing reports — the path *Sign in with GitHub* uses — carry
  raw quantities only and entitlement is not queryable from them. (The editor-token
  source reads GitHub's internal `copilot_internal/user`, which *does* report the
  premium-request entitlement — `CopilotClient.swift`. So say "GitHub's billing
  reports don't include your plan", never "GitHub doesn't expose your plan".) Settings says this in as many words. If copy implies Tokes
  "knows your allowance", it will generate support mail.
- **An organization-provided Copilot seat has no per-user billing data at all** —
  that seat is billed to the org and GitHub exposes nothing per user. Tokes says
  so explicitly rather than showing 0%. This is a GitHub limitation, not a bug,
  and it is worth *not* promising Copilot support to enterprise seat holders.

## 4. What the user actually sees

### Menu bar item (`StatusItemController.swift`)

- **Up to three vertical bars** — Session · Weekly · Model-scoped — 5pt wide on
  a 16pt track, filled bottom-up, colored by severity: **green below 60%, orange
  at 60–84%, red at 85%+** (`SeverityColor`). Slots are reserved so the item
  does not jitter in width as buckets appear; hiding the session or model-scoped
  limit in Settings removes its slot (`claudeTracks`), so the Claude group is
  one bar at minimum.
- With Copilot on, its bar sits **behind a thin vertical divider** so the two
  services read as separate groups at a glance.
- **Optional percentage text** beside the icon. **Off by default.** In Settings
  it can be set to the highest limit, or to one specific measurement (Session,
  Weekly, model-scoped weekly, Copilot). If the chosen measurement isn't in the
  current snapshot, Tokes shows the icon alone rather than substituting another
  limit's number.
- The percentage turns **red at 100%** (you are blocked) and **orange while
  polls are failing** (numbers may be stale).
- **Tooltip** on the item lists every limit and its percentage, e.g.
  `Claude usage — Session (5 hr): 62% · Weekly (7 day): 41%`.

### Popover (`PopoverView.swift`)

- Opens on **hover** after a 0.15 s dwell; **click pins it**; click outside or
  click the item again dismisses. 320pt wide.
- Per limit: severity dot, label, big percentage, a **line chart**, a reset
  countdown (`resets in 1d 2h`), and for Copilot the credits caption.
- When both services report, rows are grouped under **CLAUDE** / **GITHUB
  COPILOT** headings and **Copilot's chart line is dashed** so the two are
  distinguishable at a glance. Popover title is "Claude Usage" while only Claude
  reports, "Usage" when both do.
- Header carries Refresh / Settings / Quit buttons. Footer reads "Updated N ago".
- Failures show an inline amber banner and **keep the last known numbers on
  screen** rather than blanking. If nothing has ever been polled, the banner
  also grows an **"Open Settings…"** button — an error before any data is a
  setup problem, and the fix is put in front of the user rather than behind the
  gear.
- When a newer Tokes has been found, a blue banner under the header reads
  **"Tokes 1.6.2 is available"** with an **Update…** button. The button opens
  Settings; nothing installs from the popover (`PopoverView.updateBanner`,
  `UpdateModel.bannerText`).
- **Right-click** the menu bar item: Refresh Now / Settings… / Check for
  Updates… / Quit Tokes.

### Charts and history (`HistoryStore.swift`, `UsageChart.swift`)

- **The usage APIs report only the current instant — no history whatsoever.**
  Tokes records a local sample on every poll and keeps **8 days**, which is the
  only reason a trend line exists. This is genuinely something the vendors' own
  surfaces do not give you.
- Session chart shows the **last 6 hours**; weekly/monthly charts the **last 7
  days**. Y axis is always 0–100%. The 8 days below is *retention*, not a chart
  window: no chart shows more than 7 days, so never write "charts up to eight days".
- **The shape a line can take:** within a window, usage only climbs, and the only
  way down is a reset, straight to 0 (session every 5 h, weekly at its 7-day
  boundary, GitHub Copilot at 00:00 UTC on the 1st). The line is drawn with
  monotone interpolation (`UsageChart`, `.interpolationMethod(.monotone)`), so it
  never overshoots into a dip. The marketing captures drew wobbling lines until
  2026-11-30, when `scripts/screenshots.sh`'s synthetic history was corrected to
  this shape. Any picture or copy implying usage dips mid-window is wrong.
- Storage: `~/Library/Application Support/Tokes/history.jsonl`. JSONL, pruned
  and compacted on launch.
- A fresh install reads **"Collecting history…"** until three points exist. Copy
  should not promise instant charts.

### Settings (`SettingsView.swift`)

Four sections, in this order: **Updates**, **Claude Connection**, **GitHub
Copilot**, **Behavior**. The Claude section has **no controls** — an explanation and a Test
Connection button — because there is nothing to configure (§6).

- Both connection sections have a **Test Connection** button that resolves
  credentials, performs a real fetch, and reports pass/fail inline.
- Behavior: refresh interval (30 s / 1 min / 2 min / 5 min / 15 min), *Show in
  menu bar* picker, *Show model-specific weekly limit* toggle, *Launch at login*
  (real `SMAppService` login item, not a hack).
- Updates (`Views/UpdateSection.swift`, 1.6.1+): the running version (e.g.
  `Tokes 1.6.1`), a **Check for Updates** button, one status line ("Tokes is up
  to date." / "Tokes 1.6.2 is available." / the reason a check or install
  failed), an **Install and Relaunch** button and a **What's New** link to the
  GitHub release — both only while an update is on offer — and a *Check for
  updates automatically* toggle, on by default. See §8.

### First run

A fresh install has nothing to poll, so **the first launch ever opens Settings
by itself** — the first thing a new user sees is the way in, not a menu bar item
reporting a credentials error (`AppDelegate.applicationDidFinishLaunching`).

## 5. Behavior a user notices under stress

- **Refresh interval** default **60 s**, floored at 10 s.
- **Opening the popover never polls** (1.6.2+), on hover or on click: it shows
  the last poll's numbers and their "Updated N ago". Brushing past the menu bar
  costs the usage endpoint nothing. Off-schedule polls happen only when the user
  asks — the popover's refresh button or *Refresh Now* in the right-click menu
  (`StatusItemController.showPopover`). Before 1.6.2 opening it refreshed stale
  data; don't describe that.
- **HTTP 429**: Tokes keeps the last snapshot, shows a banner, and stops polling
  Claude entirely until the backoff passes — `Retry-After` when present (clamped
  to 30 s…15 min), otherwise 90 s doubling per consecutive 429, capped at 15 min.
  Copilot polling continues independently.
- **One provider failing never takes the other down.** The snapshot carries the
  healthy provider's fresh numbers plus the failed one's last-known values, and
  "Updated N ago" is stamped with the age of the **oldest** data in it, so the
  freshness claim is never overstated.
- Polls on **wake from sleep** (3 s after, so the network can reconnect), and
  re-polls immediately when settings change.
- 401 is retried once with re-resolved credentials, in case the owning tool
  rotated the token in between.

## 6. How a user connects

Full detail, including what is and is not sanctioned, in `docs/CREDENTIALS.md`.

### Claude — nothing to set up

- **Tokes uses the sign-in Claude Code already has on the same Mac.** It reads
  the credential Claude Code keeps in the macOS keychain (item
  `Claude Code-credentials`) and re-reads it as Claude Code refreshes it. There
  is no login screen, no token to paste, and no file to import
  (`CredentialsProvider.loadClaudeCodeToken`, `SettingsView.claudeConnectionHelp`).
- **Requirement, and it belongs in copy: Claude Code must be installed and
  signed in.** Someone who uses only claude.ai or the desktop app has nothing
  for Tokes to read. The numbers shown are still account-wide (§10 item 3).
- macOS may show a keychain-access prompt the first time.
- **Honest limitation to not paper over:** when the sign-in expires, it stays
  expired until Claude Code next answers a prompt — Claude Code refreshes only
  during a request. Until then Tokes shows a message saying so. Copy may say
  Claude needs no setup; it should not say Claude "always stays connected".
- **What copy must not claim:** that Anthropic endorses or supports this. It
  does not — there is no sanctioned way for a third-party tool to read
  subscription usage, and Tokes reads another app's stored sign-in to do it.
  The accurate framing is what Tokes does *not* do: it offers no Claude login,
  never sees prompts or code, stores no Claude credential of its own, and sends
  the token only to Anthropic's own API to read the user's own usage.

### GitHub Copilot — real sign-in, mouse only

- **"Sign in with GitHub"** in Settings: RFC 8628 device flow against **Tokes'
  own GitHub App ("Dev Tokes")**, with **exactly one fine-grained permission —
  Account → Plan: read**. Nothing else. It cannot see code, repos, or issues.
- Usage comes from GitHub's **documented per-user billing usage reports**.
- Tokes stores the token pair in its **own** keychain item and refreshes it
  itself, so this path stays connected indefinitely with no further user action.
- Three other Copilot sources exist — the editor plugin's own token / `gh` CLI
  (the default for a fresh install, because it needs no sign-in), an imported
  Copilot config file, and a pasted GitHub token. Keep them out of landing-page
  copy: Sign in with GitHub is the path to advertise.

### First-run defaults

| Setting | Default |
|---|---|
| Refresh interval | 60 s |
| Menu bar percentage | **Off** (icon only) |
| Session (5 hr) row | Shown (hide it on a plan with no 5-hour window, e.g. Claude Ultra) |
| Model-scoped weekly row | Shown |
| Copilot monitoring | **Off** |
| Claude credential source | Claude Code sign-in (the only one; not a setting) |
| Copilot credential source | editor plugin / `gh` CLI (Sign in with GitHub is one click away) |
| Copilot plan | Pro (1,500 credits) |
| Launch at login | Off |

## 7. Privacy — stated precisely

This is the strongest section of the story and every clause is checkable.

- **No account, no analytics, no telemetry, no server, no crash reporting.**
  There is no appideas.com endpoint in the app at all.
- **The complete list of hosts the app ever contacts** (grep of `Sources/`, every
  URL in the binary):
  - `https://api.anthropic.com/api/oauth/usage` — Claude usage
  - `https://api.github.com/users/{login}/settings/billing/{meter}/usage` — Copilot billing report
  - `https://api.github.com/copilot_internal/user` — legacy editor-token path only
  - `https://github.com/login/device/code` and `/login/oauth/access_token`, and
    `https://api.github.com/user` — GitHub sign-in only
  - `https://api.github.com/repos/appideasDOTcom/tokes-app/releases/latest` —
    the update check (1.6.1+). **This one is on by default**: once at launch
    and once a day, until the user turns off *Check for updates
    automatically*; with that off, only when they press Check for Updates.
  - `https://github.com/appideasDOTcom/tokes-app/releases/download/…` — the
    update itself, **only when the user clicks Install and Relaunch**. GitHub
    answers with a redirect and serves the file from
    `release-assets.githubusercontent.com` (measured 2026-11-30; that host is
    GitHub's choice and not in the binary).
  That is the entire list. Nothing is sent anywhere else, including to us.
  **A claim that needs care since 1.6.1:** the update check is the one request
  Tokes makes that is not on behalf of a service the user monitors, and it is
  on by default — so "Tokes only talks to the services you connect" is no
  longer exact, and a user with Copilot off now still contacts
  `api.github.com`. "No appideas.com endpoint" and "no server of ours" remain
  true: the update feed is the public GitHub repository.
- **What is transmitted**: a bearer token in an `Authorization` header to the
  service that issued it. The one exception is GitHub sign-in itself: the device
  flow and token refresh POST form fields to `github.com/login/...` — `client_id`,
  `device_code`, `grant_type`, `refresh_token` (`GitHubAppAuth.swift`,
  `GitHubDeviceAuth`). Never "exactly one thing: a bearer token". No identifiers, no
  prompt content — Tokes never sees or handles conversations, code, or prompts of
  any kind. **The update check and download carry no token at all** — not the
  user's GitHub token even when Copilot monitoring has one — and no identifier,
  and do not say which version is asking: the `User-Agent` is the constant
  `Tokes/1.0` (`GitHubReleaseClient.latestRelease`, pinned by
  `testAsksGitHubForTheLatestReleaseAnonymously`). GitHub necessarily sees the
  requesting IP address, as any web server does.
- **What is stored, and where**: GitHub tokens in Tokes' own keychain items;
  **no Claude credential at all** — Claude Code's sign-in is read in place and
  held only in memory; usage history as a local JSONL file; settings in the
  app's preferences domain.
- **What it reads that is not its own** — say this plainly rather than leave it
  to be discovered: Claude Code's sign-in (keychain item
  `Claude Code-credentials`, or `~/.claude/.credentials.json` where that file
  exists), and, only if the user selects the editor source for Copilot,
  `~/.config/github-copilot/` and the `gh` CLI's token. Read-only in every case.
- **Tokes is not sandboxed.** The sandboxed Mac App Store build was retired on
  2026-11-30; do not describe sandboxing or entitlements in copy.
- Nothing here is a promise about Anthropic's or GitHub's own data practices —
  copy should not imply Tokes changes those.

## 8. Distribution, updates, requirements

- **One build, distributed through Homebrew**:
  `brew install --cask appideasDOTcom/tap/tokes`. Publish that line exactly:
  on Homebrew 7 or newer the full three-part name is what grants trust to a
  third-party cask, so the shortened `brew tap …` + `brew install tokes` form
  fails (`docs/RELEASING.md`). **There is no Mac App Store
  version and there will not be one** — Apple's sandbox rules forbid reading
  Claude Code's sign-in, which is the only Claude path that works without
  setup (`docs/retired/app-store-2026-11-30.md`).
- **System requirements: macOS 14 (Sonoma) or later.** Universal binary — Apple
  silicon and Intel, both native.
- **Update mechanism (1.6.1+): Tokes updates itself, from inside the app.**
  Settings → Updates → **Check for Updates**, then **Install and Relaunch**:
  it downloads the new release, verifies it, replaces itself and restarts. No
  Terminal, no Homebrew command, no download page
  (`UpdateModel.swift`, `UpdateInstaller.swift`). What copy may and may not
  say:
  - **May say**: "updates itself", "one click to update", "checks for updates
    automatically" (at launch and daily, with a toggle to turn it off), "tells
    you in the menu bar popover when a new version is out".
  - **Must not say "installs updates automatically" or "silent updates".**
    Finding an update is automatic; installing one always takes the user's
    click (`testNothingIsInstalledWithoutBeingAsked`).
  - **May say, and it is the differentiating part**: an update is installed
    only if it is signed by APPideas' Apple Developer ID and notarized by
    Apple, and is newer than the copy running — checked by macOS's own
    code-signing machinery, not by a checksum from the download server
    (`CodeSignature.releaseRequirement`). A tampered or re-signed download is
    refused and the installed copy is left untouched.
  - It is built in: no updater framework (no Sparkle), so "the shipped
    binaries contain no third-party code" (§9) still holds.
  - **1.6.0 does not have it.** A 1.6.0 user updates once more through
    Homebrew (`brew upgrade --cask appideasDOTcom/tap/tokes`); every release
    after that reaches them in the app. Do not tell 1.6.0 users to look for a
    button that is not there.
  - A user whose account cannot write to the folder Tokes is in (a standard,
    non-admin account with Tokes in `/Applications`) is told an administrator
    must install the update. Don't promise it works without admin rights.
  - Homebrew still works for a fresh install and is unaffected: the cask is
    marked `auto_updates`, so `brew upgrade` leaves Tokes to update itself.

### What is *not* true yet — do not publish these as available

Flagging these because a landing page is exactly where they would be claimed
prematurely:

1. **The Homebrew install is live as of 1.6.0 (2026-11-30)**: the tap carries
   the cask and the release zip is Developer ID signed and notarized. Verified
   by `brew fetch` (download and checksum) and a dry-run install, not yet by a
   full `brew install` on a clean Mac.
2. **Only 1.6.0 and later are notarized.** The older release zips (v1.0.0,
   v1.2.0) are ad-hoc signed; do not link them.
3. **There is no Mac App Store listing and none is coming.** No store URL, no
   badge, no "Dev Tokes" title.

   What *is* available right now: the Homebrew cask, the notarized zips on
   the v1.6.0 and v1.6.1 GitHub releases (1.6.1 is the current one, published
   2026-11-30, and the first with the in-app updater), and the public repo,
   buildable from source.

## 9. Open source facts

- **MIT**, © 2026 Chris Ostmo / appideas.com. `LICENSE` in the repo.
- Repo: **https://github.com/appideasDOTcom/tokes-app** (public).
- **The shipped binaries contain no third-party code at all.** The one
  dependency, ViewInspector (also MIT), is a *test-only* dependency linked into
  the test target and present in no build.
- The release is built from the same public source; nothing proprietary is
  added.
- The test suite is committed and substantial (433 tests at 1.6.1, 2026-11-30),
  including rasterized pixel checks of the menu bar icon, and it makes **no network calls
  and touches no real credentials** by construction.

## 10. What I'd call genuinely differentiating

My read from the code side; weigh it against your research.

1. **It monitors two vendors in one item, with the visual vocabulary to keep them
   apart** (divider in the menu bar, grouped sections, dashed chart line). Most
   look-alikes are single-vendor.
2. **Local history the APIs do not provide.** Both endpoints are instantaneous —
   whatever trend line any tool shows, it recorded itself. Tokes keeps 8 days and
   says so, and the charts are the app's most-screenshotted surface.
3. **It monitors the *plan*, not one client.** The Claude buckets are account-wide,
   so what it shows is what claude.ai and the desktop apps are also spending.
4. **Connecting is close to nothing.** Claude needs no setup at all if Claude
   Code is signed in; Copilot is one GitHub sign-in with a single read-only
   permission (Plan: read — it cannot see your code). Open source is what makes
   "read-only, sent nowhere but the vendor's own API" checkable rather than a
   claim. **This item used to say Tokes never reads another app's credential
   store. That is no longer true and must not be repeated** — it now reads
   Claude Code's sign-in, by design.
5. **It degrades honestly.** Rate limits back off instead of hammering; a failed
   provider keeps its last numbers with an accurate age rather than pretending;
   "Updated N ago" reflects the oldest data present. Small, but it is the
   difference between a monitor you trust and one you double-check.
6. **It costs nothing and takes nothing**: free, no account, no telemetry, no
   server, under 5 MB, no Dock icon.

## 11. Cosmetic caveats you may notice in captures

Neither is a defect to fix before launch (both are recorded in
`docs/FOLLOW-UPS.md`), but you'll see them and should not build copy on them:

- **Menu bar bar fills read ~15.6 percentage points low** at magnification: the
  fill's 2.5pt corner radius on a 5pt-wide bar makes the cap a full semicircle,
  so the eye reads the level at `h - 2.5`. Not yet fixed.
  Consequence for copy: don't write anything that asks the reader to read a
  *value* off the bars — they are a severity signal, and the number is the text.
- **"Premium requests" and "Credits" both appear**: the Settings toggle says
  "Also monitor Copilot premium requests" while the row can say "Copilot
  Credits". Frozen deliberately — the toggle string is quoted in App Review notes
  and depicted in the store frames.

## 12. Copy constraints I'd ask you to honor

These come from App Review work and are cheap to respect:

- **Never "Claude Code limits"** — they are Claude account plan limits (§2).
- **Always "GitHub Copilot"**, never bare "Copilot", at least on first and
  prominent uses; the non-affiliation line quotes the full trademark.
- **Non-affiliation belongs on the page**: Tokes is independent, not affiliated
  with, endorsed by, or sponsored by Anthropic or GitHub; "Claude" and "GitHub
  Copilot" are their owners' trademarks, used only to describe what Tokes
  monitors.
- **Requires the user's own active Claude subscription and/or GitHub Copilot
  seat.** Tokes does not provide, resell, or include either service.
- Store-listing fields deliberately avoid brand names in name/subtitle/keywords
  (Guideline 5.2.1 risk). That constraint is Apple's field-level one and does
  **not** bind a landing page — naming both services on the site is fine and is
  the reason someone finds it.
- Existing URLs the store listing already points at, so the page needs to live
  at the first one: support/marketing `https://appideas.com/tokes/`, privacy
  policy `https://appideas.com/privacy-policy/`.
