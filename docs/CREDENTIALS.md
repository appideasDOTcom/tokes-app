# How a user connects Tokes

The two providers are connected by completely different mechanisms, for a
reason that is not obvious from the code: **GitHub sanctions third-party
access to a user's own usage and Anthropic sanctions nothing.** Read this
before changing any credential path — several designs that look obviously
better are already eliminated at the bottom of this file.

| | Copilot | Claude |
|---|---|---|
| Mechanism | GitHub App device-flow sign-in (recommended), or the editor plugin's token | Claude Code's own sign-in, read from where Claude Code keeps it |
| User actions | Mouse only | None |
| Stays fresh | Yes — Tokes refreshes its own tokens | Yes — Claude Code refreshes it; Tokes re-reads |
| Sanctioned | Yes, documented endpoints | No — see *Where this stands with Anthropic* |
| Sources offered | `githubApp`, `editor` (default), `importedFile`, `manual` | one; nothing to choose |

There is one build. The sandboxed Mac App Store flavor, and the guided
export/import path that existed only because of it, were retired on
2026-11-30 — `retired/app-store-2026-11-30.md`.

---

## Copilot: "Sign in with GitHub"

`CopilotCredentialSource.githubApp` — the sanctioned path, and the only one in
the app that is permanent and needs no terminal.

**Registration.** A GitHub App named **"Dev Tokes"** (App ID 4666350, registered
2026-08-20), with exactly one fine-grained permission: *Account → Plan: read*.
The client ID `Iv23lipdHFpNL7ZW67E4` lives in `GitHubAppConfig.clientID` and is
**public by design** — the device flow uses no client secret, and *refreshing* a
device-flow token needs none either, which is what makes a secret-free desktop
app possible at all. Re-registration steps are in
`docs/.private/github-app-setup.md`.

**Sign-in.** RFC 8628 device flow, driven by `GitHubConnectModel` (state machine)
and rendered by `SettingsView.githubSignInControls` (phases only). Settings shows
a user code, the user enters it at github.com/login/device, Tokes polls until
GitHub answers, then stores a `GitHubAppTokens` JSON blob in **Tokes' own**
keychain item — service `com.appideas.tokes`, account `github-app-oauth`.

**Staying connected.** `GitHubBillingFetcher` refreshes on expiry *and* retries
once on a 401, because an access token can die between the check and the
response. Two non-obvious invariants, both load-bearing:

- **The rotated pair is persisted before it is used.** A refresh rotates the
  refresh token, so a lost write is a lost session — not a retryable error.
- **A dead session surfaces as `notConnected`**, never as a transport error,
  because that is the one error Settings answers with a sign-in button.

**Usage numbers.** `GET /users/{login}/settings/billing/{meter}/usage` — the
documented per-user billing reports. Tokes tries `ai_credit` first and falls
back to `premium_request`; AI credits replaced premium requests on 2026-06-01
and only grandfathered annual plans still have rows on the legacy meter. The
login is captured once at sign-in because the URL addresses the user by name.

Three consequences of the reports carrying *raw quantities only*:

- **The allowance is not queryable and the plan is not either**, so the user
  picks it (`CopilotPlan`: Pro 1,500 / Pro+ 7,000 / Max 20,000 AI credits;
  300 / 1,500 / 1,500 premium requests, plus a custom escape hatch). The
  percentage is measured against that choice — if it looks wrong, the plan
  picker is the first thing to check, not the arithmetic.
- **The reset date is derived, not reported** — both meters reset 00:00 UTC on
  the 1st.
- **The series id stays `copilot_premium` on both meters** so a user's history
  survives their account migrating from premium requests to AI credits. The
  *label* changes; the id must not.

**The one empty state that isn't a bug:** an org-provided Copilot seat is billed
to the organization, and GitHub exposes no per-user billing for it. That is a
GitHub limitation, and `GitHubAuthError.noBillingData` says so in as many words
rather than showing zero.

Tests: `GitHubAppAuthTests`, `CopilotBillingTests`, `GitHubSourceModelTests`,
`UsagePollerGitHubDispatchTests`.

---

## Claude: Claude Code's own sign-in

`CredentialsProvider.loadClaudeCodeToken` — the only Claude path. It reads,
in order:

1. `~/.claude/.credentials.json` — where Claude Code keeps its sign-in on
   platforms without a keychain. Absent on a current macOS install; read first
   because it needs no keychain access when it exists.
2. The `Claude Code-credentials` keychain item through `/usr/bin/security`.
   Preferred over calling the Security framework directly because the
   keychain's approval sticks to `/usr/bin/security`, so it survives rebuilds
   of an ad-hoc-signed Tokes.
3. The same item through `SecItemCopyMatching`.

Nothing is configured and nothing is stored: there is no source picker, no
token field, and no file to import. Settings shows a paragraph
(`SettingsView.claudeConnectionHelp`) and a Test Connection button.

**Tokes is a passive reader.** It re-reads the sign-in whenever its cached
token is within 60 s of expiry and never refreshes the token itself. That is
not laziness — a refresh rotates the refresh token, so a second client on the
same chain knocks Claude Code out of its own session.

**An expired sign-in recovers when Claude Code answers a prompt, not when it
is opened.** Claude Code refreshes an expired token only *during* an API
request (measured 2026-09-28: a prompt at 05:46:48Z still saw the expired
token; Claude Code refreshed while answering it at 05:46:52Z). So after an
overnight expiry the keychain holds a dead token until the user's next reply,
and Tokes shows `UsageError.unauthorized`, whose text says exactly that —
"send Claude Code a prompt". Tokes then picks the new token up on its next
poll with no action from the user. This is the whole reconnect story, and it
replaced the export → import → hook sequence the import path needed.

**The residual limitation:** someone who does not use Claude Code between an
expiry and looking at Tokes sees stale Claude data until their next prompt.
That closes only if Anthropic ever provides a sanctioned way to read usage.

### Where this stands with Anthropic

Unsanctioned, and it is better to say so than to imply otherwise. Anthropic's
legal-and-compliance page (*Authentication and credential use*) says OAuth
authentication "is designed to support ordinary use of Claude Code and other
native Anthropic applications", that third-party developers may not "offer
Claude.ai login into their own applications, or … route requests through Free,
Pro, Max, or Ultra plan credentials on behalf of their users", and — in the
text as read on 2026-11-30 — that developers "may not collect, store, or
intermediate Claude.ai credentials or session tokens".

What Tokes does against that: it offers no login, routes no inference, runs
only on the user's own Mac, and sends the token nowhere but
`api.anthropic.com/api/oauth/usage` to read that user's own usage. Since
2026-11-30 it also *stores* no Claude credential — the pasted-token source was
the one place it did, and it is gone. But it is still a third-party tool using
a subscription token, against an undocumented endpoint. Anthropic can change
or close that without notice, and "the user is the actor" was never an
Anthropic distinction: it was the shape Apple's Guideline 2.5.2 forced on the
App Store build.

An outreach asking for a sanctioned read-only usage surface was sent
2026-08-20 (`.private/anthropic-permission-request.md`); no reply.

Tests: `ClaudeCredentialParsingTests`, `TokenCachingTests`,
`ClaudeConnectionTestTests`, and the Claude cases in
`SettingsInteractionTests`. The loader itself is deliberately untested — it
reads the real sign-in of whoever runs the suite. Everything above it takes an
injected loader (`CredentialsProvider.loadTokenOverride`,
`SettingsView.loadClaudeToken`).

### Upgrading from 1.4.x

Older builds could have `credentialSource` set to `manual` or `importedFile`,
a stored bookmark, and a pasted token in the keychain. On first launch
`AppDelegate.migrateSettings` deletes the two defaults keys and
`CredentialsProvider.removeLegacyManualToken` deletes the keychain item; the
user lands on Claude Code sign-in with nothing to do.

What Tokes cannot clean up is in *Claude Code's* configuration: a user who
installed the optional refresh hook still has it in `~/.claude/settings.json`,
writing a live token to `~/.claude/tokes-credentials.json` after every reply.
Nothing reads that file now. Release notes for the first Homebrew release must
tell them to remove the hook entries and delete the file.

---

## First run

**The first launch ever opens Settings by itself.** With Claude Code signed in
there is nothing to do there but see that it says so; without it, the first
thing the user sees is what is missing, not a menu bar item reporting a
credentials error. (The behaviour predates the single Claude source, when a
fresh install genuinely had nothing to poll; whether it is still wanted is in
`FOLLOW-UPS.md`.) A setup error in the popover
also grows an "Open Settings…" button (`PopoverView.offersSettingsShortcut`:
an error with *nothing ever polled* is a setup problem; once data has flowed,
an error is a hiccup and the banner stays compact).

**`AppDelegate.isFirstRun` reads the persistent domain by name, not
`object(forKey:)`.** The registration domain is process-global and volatile:
once anything has called `register(defaults:)`, every key reads as set through
every `UserDefaults` instance and "did the user ever set this?" can no longer be
asked that way. It also treats *any* persisted configuration as evidence of a
prior run, so an upgrade install that predates the marker key is never mistaken
for a fresh one. Both properties are easy to break with an innocent-looking
refactor. Tests: `FirstRunTests`, `PopoverOnboardingTests`.

---

## Dead ends — measured, and not to be re-proposed

Each of these looks like the obvious answer at some point during a session.
They are all closed:

- **A Mac App Store build.** Shipped as far as review and rejected as
  non-working, which recurs by construction: a reviewer has no Claude
  subscription. And the sandbox rules out the keychain read above (Guideline
  2.5.2 — the kernel *permits* it, the guideline does not). Retired
  2026-11-30; see `retired/app-store-2026-11-30.md`.
- **A user-run export plus an imported credentials file, kept fresh by a
  Claude Code hook.** This was the App Store build's Claude path and it
  worked, but only through three manual steps and a hand-merged hook, and
  reconnecting after an expiry meant repeating part of it. It existed solely
  because that build could not read the keychain. Do not bring it back as an
  "alternative" source: with the keychain read available it adds a token file
  on disk and nothing else.
- **A `UserPromptSubmit` (or `SessionStart`) hook as the refresh trigger.**
  Both fire *before* Claude Code's first API request of a turn, and the token
  is refreshed only during one — so after an expiry they capture the dead
  token. `Stop` was the event that worked. Moot now, recorded because it is
  the first hook anyone reaches for.
- **Have the user paste an OAuth access token.** Measured against a live `max`
  subscription: hours, no refresh. It survived as a source only because an App
  Store reviewer needed some way in. Removed 2026-11-30.
- **A demo / sample-data mode.** Built 2026-08-20, shipped in build 5, and
  removed from the source the same day on the operator's instruction. It
  removed *App Review's* dependency on a credential while leaving real users
  with no way to connect, disguising the blocker as solved.
- **Tokes doing its own Claude OAuth**, including borrowing Claude Code's Client
  ID Metadata Document. Mechanically plausible — refresh tokens rotate and renew
  indefinitely, so a chain never expires — but Anthropic publishes no
  `/.well-known/oauth-authorization-server` on any of its hosts (no registration
  endpoint), and borrowing Claude Code's `client_id` would make the consent
  screen read "Claude Code" inside an app named Dev Tokes. That is an honesty
  objection, not a technical one. **And Anthropic's policy forbids offering
  Claude.ai login regardless of whether it would work**, which settles it.
- **Tokes refreshing Claude Code's token itself.** Refresh rotates; two clients
  on one chain knock each other out.
- **`claude setup-token`.** Its tokens carry `user:inference` scope and get 403
  on the usage endpoint.
