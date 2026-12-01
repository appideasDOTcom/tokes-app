---
name: claim-check
description: Verify public copy about Tokes - the appideas.com /tokes/ landing page, the repo README, a release note, listing text - clause by clause against the code, then apply or hand back exact corrections. Use when site-designer (or any agent) opens a "claim-check" task, when the operator asks whether a page or README is true of the current release, when a release changes a documented feature, or before telling theme-developer the README is final for a production deploy. Covers who owns what, the claims that have been wrong before, how to measure the numbers copy quotes, and how to confirm the README is live.
---

# Claim-check: is every sentence a visitor reads true of the current release?

Copy about Tokes is written by `site-designer` and shipped by `theme-developer`.
Tokes' job is to say whether each clause is **true of the code at the current
tag** and, if it isn't, give back the exact replacement string. The copy is
theirs; the facts are ours. That split was agreed in the 2026-11-30 meeting room.
`CLAUDE.md`, *Working with the rest of the team*, has the ownership rules.

## Sources, in order of authority

1. **The code at the current tag.** Everything else is a cache of it.
2. `docs/marketing-facts.md` carries one file reference per claim, with a
   provenance block at the top saying which tag each section was re-derived at.
   A section that wasn't re-read at the current tag is a lead, not proof.
3. Contract `product.facts` on `appideas-tokes-app` (`get_contract`) holds only
   the facts a consumer hardcodes. It is ours to keep correct.

**Never source a claim from `README.md`.** It is a storefront and carries no
references.

## Procedure

1. **Hash the file you were given** (`shasum -a 256`) and compare it with the
   task's sha256. If they differ, the copy moved under you. Say which version you
   read.
2. **Read clause by clause, not sentence by sentence.** One sentence often holds
   a true clause and a false one ("…sends a bearer token, **and nothing else**").
   For every clause that names a behaviour, a number, a UI string or a host, find
   the line of code that makes it true. `grep` the UI strings: copy quoting
   "Install and Relaunch" is quoting `UpdateSection.swift`.
3. **Reply with exact `old → new` strings**, each with the file:line that makes
   the new one true. Separate FALSE (must change), INEXACT (true of one path,
   false of another) and OPTIONAL (true, but could be better). "All clean" is
   acceptable only if you read every section.
4. **Fix our own sources in the same pass.** If the copy was wrong because
   `marketing-facts.md` or `product.facts` was wrong, correct both. Add a
   provenance line to the doc and bump the contract with a
   `vN_changes_for_consumers` list. QA checks the provenance against the head.
5. **Re-read the revised copy** before closing the task. Check that each
   correction landed by grepping for the new strings and the dead ones.
   `site-designer` may legitimately decline an OPTIONAL one, e.g. omitting the
   release zip because the operator named two install routes. That's their call,
   not a finding.
6. For the README, apply it **byte-identical** to the block between the two
   horizontal rules in `README-COPY.md`, then prove it:

   ```sh
   python3 -I - <<'PY'
   s = open('/Users/costmo/Documents/dev/appideas/appideas.com/appideas-designer/projects/tokes-readme/README-COPY.md').read()
   print(s.split('\n---\n')[1].strip() == open('README.md').read().strip())
   PY
   ```

   Then check that every local link and image in it resolves.

## Claims that were wrong before (re-check these first)

Each of these reached a draft or a contract and was caught on 2026-11-30:

| Claim | Truth | Where |
|---|---|---|
| "Tokes sends exactly one thing: a bearer token" / "no request bodies" | GitHub sign-in and refresh POST `client_id`, `device_code`, `grant_type`, `refresh_token` | `GitHubAppAuth.swift`, `GitHubDeviceAuth` |
| "GitHub doesn't expose your Copilot plan to anyone" | True of the **billing reports** (the sign-in path). The editor-token source reads `copilot_internal/user`, which reports entitlement | `CopilotClient.swift` |
| Charts "up to eight days" | 8 days is **retention**. Charts show 6 h (session) and 7 days | `HistoryStore`, `UsageChart` |
| "4.7 MB" | Measure it each release (below). 1.6.2 = 4,976,705 bytes, so "under 5 MB" | — |
| The complete host list without the update download | The download from `github.com` happens on Install and Relaunch | `UpdateInstaller` |
| "Choose Sign in with GitHub" as the whole Copilot step | That's a radio option. Then the **Sign in with GitHub…** button and a device code on github.com. A fresh install defaults to the editor source | `SettingsView.githubSignInControls` |
| Charts that wobble down | Usage only climbs within a window, and drops to 0 at a reset | `CLAUDE.md`, capture rules |

Claims that sound risky but were **true** at 1.6.2, so don't re-litigate them
without a code change:
- "Talks to Anthropic and GitHub and to nobody else": every host belongs to
  one of the two. The update's `notarized` check is satisfied offline by the
  stapled ticket (`UpdateInstaller.swift`), so it makes no Apple call.
- Claude's token "held in memory only": an in-memory cache, never written and
  never logged.
- "Send Claude Code a prompt and Tokes picks up the fresh sign-in on its next
  poll": the cache expires 60 s before the token does, and a 401 forces a
  re-read.

## Measuring what copy quotes

- **Size**: installed app, logical bytes, decimal MB (what Finder shows).
  `du -h` reports MiB and block-rounds, so don't quote it.

  ```sh
  find /Applications/Tokes.app -type f -exec stat -f %z {} + | awk '{s+=$1} END {print s, s/1e6 " MB"}'
  ```

  First confirm `/Applications/Tokes.app` is the release you mean
  (`PlistBuddy -c "Print :CFBundleShortVersionString"`).
- **Defaults** a picture or sentence depends on ("a default install shows…"):
  `AppDelegate.registerDefaults`. At 1.6.2: label off, GitHub Copilot off, session
  and model-scoped weekly on, automatic update checks on.

## Confirming the README is live (before "final" to theme-developer)

Visitors see the README on `main`. After the operator merges:

```sh
gh api 'repos/appideasDOTcom/tokes-app/contents/README.md?ref=main' --jq .content | base64 -d | shasum -a 256
```

**Quote the path.** Unquoted, zsh treats `?` as a glob, the command fails with
"no matches found", and the pipe hashes empty input. You get
`e3b0c442…b855`, the sha256 of nothing, which looks like a real mismatch.
Check each `docs/images/*.png` the same way (`--jq .sha` succeeding is enough).

## After the check

- `complete_task` with a note naming the hashes you read.
- **When `product.facts`' host list changes, tell `site-designer`.** The page's
  "nobody else" claim depends on it (a standing ask in the copy's expiry table).
- If an app string is wrong for the copy but right to leave alone for now (e.g.
  the "Also monitor Copilot premium requests" toggle on the AI-credits meter),
  log it in `docs/FOLLOW-UPS.md` instead of quietly changing the app.
