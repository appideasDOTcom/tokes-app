# Tokes

**Know how much Claude you have left.** Tokes is a tiny macOS menu bar app that shows
how much of your Claude plan and GitHub Copilot allowance is left, before you hit the
limit.

```sh
brew install --cask appideasDOTcom/tap/tokes
```

Free and open source · macOS 14 or later · Apple silicon and Intel

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/popover-dark.png">
    <img src="docs/images/popover-light.png" width="320" alt="The Tokes popover: Claude's session, weekly, and per-model limits and the GitHub Copilot credits, each with a percentage, a chart, and a reset countdown. The Claude charts drop to zero where the limit reset.">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-bar-dark.png">
    <img src="docs/images/menu-bar-light.png" width="728" alt="The Tokes menu bar item, magnified: three Claude bars in red, green, and orange, a divider, the GitHub Copilot bar in green, and 88% beside them.">
  </picture>
</p>

## What you get

- **A warning before the wall.** Bars in your menu bar, one for each Claude limit,
  turn from green to orange to red as you spend. There is nothing to open.
- **The detail on hover.** Hover the icon for a chart, a percentage, and a reset
  countdown for every limit. Click to pin it.
- **History the vendors don't keep.** The usage APIs report only the current instant.
  Tokes keeps eight days on your Mac, so the charts show the trend.
- **Claude with nothing to set up.** Tokes uses the sign-in Claude Code already has on
  your Mac. There is no login screen and no token to paste.
- **GitHub Copilot in one sign-in.** Turn it on in Settings and choose **Sign in with
  GitHub**. Tokes asks for one read-only permission, *Account → Plan: read*, and
  cannot see your code.
- **Updates from inside the app.** Tokes tells you when a new version is out.
  **Settings → Updates → Install and Relaunch** does the rest.
- **Your usage stays yours.** No account, no analytics, and no server of ours. Tokes
  talks to Anthropic and GitHub and to nobody else, and you can read the code that
  does it.

## Get started

1. **Install it.** You need [Homebrew](https://brew.sh).

   ```sh
   brew install --cask appideasDOTcom/tap/tokes
   ```

2. **Open Tokes.** Settings opens by itself the first time. If Claude Code is signed
   in on this Mac, your Claude limits appear in the menu bar. If macOS asks for
   keychain access, choose **Always Allow**.
3. **Add GitHub Copilot if you use it.** In Settings turn on GitHub Copilot and choose
   **Sign in with GitHub**. Click **Sign in with GitHub…**, approve the code on GitHub,
   and pick your plan.

### What you need

- macOS 14 (Sonoma) or later.
- For Claude: your own Claude subscription, with Claude Code installed and signed in
  on the same Mac.
- For GitHub Copilot: your own Copilot plan. GitHub publishes no per-user usage for a
  seat that an organization provides, so Tokes has nothing to show for one.

### Good to know

- The Claude limits are your account plan's limits. claude.ai and the Claude apps
  draw down the same ones.
- If the Claude sign-in expires, send Claude Code a prompt. Tokes picks up the fresh
  sign-in on its next poll.
- The GitHub Copilot percentage is measured against the plan you pick, because GitHub's
  billing reports don't include your allowance.
- GitHub Copilot can also connect through your editor's sign-in or the `gh` CLI, an
  imported config file, or a pasted token.
- Charts read "Collecting history…" until Tokes has a few samples.

## More

- [How Tokes gets the numbers](docs/CREDENTIALS.md)
- [Every control, the history file, and installing](docs/HOW-IT-WORKS.md)
- [How updates work](docs/UPDATES.md)
- [Build from source and run the tests](docs/DEVELOPMENT.md)
- [The product page](https://appideas.com/tokes/)

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Chris Ostmo / appideas.com.

Tokes is an independent project, not affiliated with, endorsed by, or sponsored by
Anthropic or GitHub. Claude and GitHub Copilot are trademarks of their respective
owners, used here only to describe what Tokes monitors.
