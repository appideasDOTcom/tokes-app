# How Tokes works

The detail behind the README: every control, where the history lives, and how
installation works. How Tokes gets the numbers — both providers' credentials and
endpoints — is [`CREDENTIALS.md`](CREDENTIALS.md); how it updates itself is
[`UPDATES.md`](UPDATES.md).

## What it shows

Tokes shows the limits your **Claude account plan** carries — **Session (5 hr)**,
**Weekly (7 day)**, and the **weekly model-scoped** limit (currently "Fable"). These are
plan-wide, not Claude Code's: claude.ai and the Claude apps draw down the same buckets.
Optionally it also tracks your **GitHub Copilot** usage — AI credits (or premium
requests, on a grandfathered plan) against your monthly allowance.

- **Menu bar icon**: up to three vertical bars (Session · Weekly · Model; the Session and
  Model bars disappear when those limits are hidden in Settings), filled bottom-up and
  colored by severity (green → orange ≥ 60% → red ≥ 85%). Optional text label showing one
  percentage — either the highest of them, or a specific limit you pick in Settings. With
  Copilot enabled, its bar appears behind a thin divider so the provider groups read
  separately.
- **Hover** the icon to drop down a popover with a line chart per limit (session chart shows
  the last 6 hours, weekly/monthly charts the last 7 days), current percentage, and reset
  countdowns. When both providers report, sections are grouped under **Claude** /
  **GitHub Copilot** headings and Copilot's chart line is dashed so the two are easy to
  tell apart. **Click** to pin the popover; click outside or click the icon again to dismiss.
- **Right-click** for Refresh / Settings / Check for Updates / Quit.
- **Settings** (gear in the popover): Copilot on/off and its credential source, refresh interval,
  launch at login, software update (see [`UPDATES.md`](UPDATES.md)), and **Show in menu bar** — off, the highest value, or one specific
  measurement (Session, Weekly, the model-scoped weekly, or Copilot Premium). The
  session, model-scoped and Copilot entries are offered only while those are switched on
  (hide the session limit on a plan without a 5-hour window, such as Claude Ultra); if the
  measurement you picked isn't in the current snapshot, the menu bar shows the icon alone
  rather than another limit's number. The **first launch ever** opens Settings by itself.

## History

The APIs only report *current* utilization, so Tokes records a local sample on every poll
(`~/Library/Application Support/Tokes/history.jsonl`, pruned to 8 days) to draw the charts. Charts fill in as
the app runs, and read "Collecting history…" until there are enough points.

## Installing with Homebrew

```sh
brew install --cask appideasDOTcom/tap/tokes
```

The build is Developer ID signed and notarized, so it opens without a Gatekeeper
prompt. Type the full `appideasDOTcom/tap/tokes` name: on Homebrew 7 or newer that
is what tells Homebrew you trust the cask.

Homebrew is the way to install it. Each [GitHub release](https://github.com/appideasDOTcom/tokes-app/releases/latest)
also carries the same notarized zip, for anyone without Homebrew. There is no Mac App
Store version: Apple's
sandbox rules forbid reading Claude Code's sign-in, which is the one Claude path that
works without setup ([`retired/app-store-2026-11-30.md`](retired/app-store-2026-11-30.md)).
