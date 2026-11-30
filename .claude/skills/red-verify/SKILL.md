---
name: red-verify
description: Prove that Tokes' tests actually guard a piece of code by breaking it on purpose (a mutation pass) and confirming a test goes red. Use after writing tests for anything where a silent regression would hurt - a safety check, a credential path, a scheduling rule, a button's wiring - before handing a PR to appideas-qa (who runs the same kind of pass), or when asked whether a test "would catch it". Covers the committed driver (scripts/mutation-pass.py), how to write a mutation set, and how to read the verdicts.
---

# Red-verify: a mutation pass over your own tests

A green suite says the code works. It does not say the tests would notice if
it stopped working. `appideas-qa` checks exactly that on every PR, and flags a
test that goes red "for an incidental reason" (`CLAUDE.md`, *Working with the
rest of the team*). Run the pass yourself first.

## The tool

```sh
scripts/mutation-pass.py updater --check    # do the patterns still match? (seconds)
scripts/mutation-pass.py updater --list
scripts/mutation-pass.py updater --only notarized --only downgrade
scripts/mutation-pass.py updater            # the whole set, ~13 minutes
```

For each mutation it applies a text edit to one file under `Sources/`, runs
`swift test --filter <the set's FILTER>`, records whether anything failed, and
puts the file back. Verdicts:

| Verdict | Meaning | What to do |
|---|---|---|
| `RED (n): tests…` | a test noticed | read *which* test - see below |
| `SURVIVED` | suite green with the check broken | a real gap: write the test |
| `BUILD` | the mutant did not compile | the mutation is wrong, not the tests |
| `STALE` | the `old` text is not in the file exactly once | the source moved; re-point the mutation |

The committed sets: `scripts/mutations/updater.py` (51 mutations over the
in-app updater, all red on 2026-11-30) and `scripts/mutations/popover-refresh.py`
(5 mutations: opening the popover must never poll, the refresh button must;
all red on 2026-11-30 — run `--check` whenever you edit `showPopover`, the
hover handlers, or `onRefresh` in `StatusItemController`). Run `--check` whenever you edit
`Update*.swift`, `UpdateSection.swift`, or the updater lines of
`SettingsView` / `PopoverView` - a rewrite that makes a mutation STALE is the
moment to fix it, while you still know what the line became.

## Running it safely

It edits tracked source in place, so:

- **It refuses to start on dirty files** (only the ones the set touches).
  That is what lets it prove the restore with `git diff` at the end. You
  cannot commit (the operator does all git), and your new tests are
  uncommitted by definition, so run it in a **scratch copy with a throwaway
  git baseline** — the operator's repo is never touched, and this is not a
  commit to their history (used for `popover-refresh`, 2026-11-30):

  ```sh
  rm -rf /tmp/tokes-mutation-scratch && mkdir /tmp/tokes-mutation-scratch
  rsync -a --exclude .build --exclude build --exclude .git ./ /tmp/tokes-mutation-scratch/
  cd /tmp/tokes-mutation-scratch && git init -q && git add -A \
    && git -c user.name=scratch -c user.email=scratch@localhost commit -qm baseline
  python3 scripts/mutation-pass.py <set>     # from inside the scratch copy
  rm -rf /tmp/tokes-mutation-scratch          # literal path, never a variable
  ```

  It rebuilds from nothing there (no `.build`), so the first mutation is
  slow; a 5-mutation set took about four minutes in total.
- **Do not build, test, or edit `Sources/` while it runs.** You would compile
  a mutant, and a red suite in your other terminal would be the mutation's.
- **Run a full set in the background with a real timeout**: ~15 s per
  mutation. The first ad-hoc version of this was started with a 10-minute
  limit for a 13-minute job; it happened to finish. The driver now restores
  the source on SIGTERM/SIGINT/SIGHUP as well as in a `finally`, and that was
  tested by killing it mid-mutation - but give it the time anyway.
- It ends with either `source restored: git diff is clean` or a WARNING. On a
  WARNING, look at `git diff -- Sources` before anything else.

## Writing a mutation set

`scripts/mutations/<name>.py` defines `FILTER` and `MUTATIONS`, a list of
`(description, file, [(old, new), ...])`. Copy `updater.py`.

- **One mutation, one idea**, named for the *behaviour* that breaks ("installer
  allows a same-version reinstall"), not the edit ("change > to >=").
- **`old` must be unique in its file.** Include enough of the line, or the
  line before it, to make it so. Two mutations that need the same line each
  carry their own `new` (see `HOSTED` in `updater.py`).
- **Prefer the smallest edit that still compiles**: drop a `guard`, flip a
  comparison, `|| true`, replace a call with `_ = arg`. An edit that leaves a
  variable unused or a `try` with nothing throwing compiles with a warning,
  which is fine.
- **Mutate what matters, in the order a reader cares about.** For the updater
  that was: what can reach the user's disk, what counts as a release, when it
  asks and that it never installs unasked, then whether the buttons reach the
  model.
- A change that needs two edits in one file (move a view from the top of a
  form to the bottom) is one mutation with two pairs.

## Reading a RED

RED is necessary, not sufficient. Check the test names it lists:

- **The right test for the right reason.** "installer skips the signature
  check" should be caught by tests about unsigned and tampered bundles, and it
  is. If a mutation is caught only by a test about something else, the direct
  test is missing.
- **Many tests red (20+) usually means the mutant broke the fixture path**,
  not that the check is well guarded - "version comparison reversed" reds 24
  tests because everything downstream compares versions. That is fine when at
  least one of them is the direct test (`testOrdersNumericallyNotLexically`).
- **A ViewInspector "not found" is the incidental reason QA flags.** A view
  test should fail on an assertion about behaviour (a counter, a model state),
  not because an element it looked up by title vanished for an unrelated
  reason.

## What this does not replace

- A check that needs the real world - the Developer ID signature, a real
  relaunch, GitHub's real answer - is proved by `scripts/e2e-update.sh`, not
  by a mutation over fixtures.
- Coverage numbers (`scripts/coverage-regions.py`) answer "was this line
  executed", which is a weaker question than "would a test fail if it were
  wrong". Lines executed by a test that asserts nothing survive every
  mutation.
