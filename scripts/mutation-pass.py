#!/usr/bin/env python3
"""Mutation ("red-verify") pass: break one thing in Sources/, run the tests
that should notice, expect red, put the source back. Repeat per mutation.

    scripts/mutation-pass.py updater              # every mutation in the set
    scripts/mutation-pass.py updater --check      # patterns still match? runs nothing
    scripts/mutation-pass.py updater --list
    scripts/mutation-pass.py updater --only notarized --only downgrade

A set is scripts/mutations/<name>.py defining FILTER (a `swift test --filter`
regex) and MUTATIONS: a list of (description, file, edits), where edits is a
list of (old, new) string pairs applied to that one file. Every `old` must
occur EXACTLY once - a pattern that has drifted is reported as STALE, never
silently skipped, because a skipped mutation reads as a caught one.

Verdicts:  RED       a test failed - the check is guarded (lists up to 3 tests)
           SURVIVED  the suite stayed green with the check broken: a real gap
           BUILD     the mutant did not compile - rewrite the mutation
           STALE     `old` not found exactly once - the source moved on

Exit status is 0 only if every mutation run was RED.

Safety, because this edits tracked source in place:
  * refuses to start unless the files it will touch are clean in git, so
    "restored" can be proven with `git diff` rather than assumed;
  * restores in a `finally` AND on SIGTERM/SIGINT/SIGHUP - a background run
    killed at its timeout would otherwise leave a mutant on disk;
  * re-checks `git diff --quiet` on those files at the end and says so.
Do not build, test or edit Sources/ while it runs: you would be compiling a
mutant. Budget ~15 s per mutation (the updater set, 51 mutations, took about
13 minutes) and give a background run a timeout to match.
"""
import importlib.util
import pathlib
import re
import signal
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SETS = ROOT / "scripts" / "mutations"


def load(name):
    path = SETS / f"{name}.py"
    if not path.exists():
        names = ", ".join(sorted(p.stem for p in SETS.glob("*.py")))
        sys.exit(f"no mutation set {name!r}. Available: {names}")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.FILTER, module.MUTATIONS


def stale(text, edits):
    return [old for old, _ in edits if text.count(old) != 1]


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith("-"):
        sys.exit(__doc__)
    test_filter, mutations = load(args[0])
    only = [args[i + 1] for i, a in enumerate(args) if a == "--only" and i + 1 < len(args)]
    if only:
        mutations = [m for m in mutations if any(o in m[0] for o in only)]

    if "--list" in args:
        for name, path, _ in mutations:
            print(f"{path}: {name}")
        return 0

    if "--check" in args:
        bad = 0
        for name, path, edits in mutations:
            if stale((ROOT / path).read_text(), edits):
                bad += 1
                print(f"STALE     {name}  ({path})")
        print(f"{len(mutations) - bad} of {len(mutations)} mutations still match their source")
        return 1 if bad else 0

    files = sorted({path for _, path, _ in mutations})
    dirty = subprocess.run(["git", "status", "--porcelain", "--"] + files, cwd=ROOT,
                           capture_output=True, text=True).stdout.strip()
    if dirty:
        sys.exit("refusing to run: these files have uncommitted changes, so a restore "
                 "could not be verified against git:\n" + dirty)

    current = {}  # path -> original text of the file being mutated right now

    def restore(*_):
        for path, text in list(current.items()):
            (ROOT / path).write_text(text)
            current.pop(path, None)

    def on_signal(signum, _frame):
        restore()
        sys.exit(f"interrupted by signal {signum}; source restored")

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, on_signal)

    results = []
    for name, path, edits in mutations:
        target = ROOT / path
        original = target.read_text()
        if stale(original, edits):
            verdict = "STALE"
        else:
            mutant = original
            for old, new in edits:
                mutant = mutant.replace(old, new)
            current[path] = original
            try:
                target.write_text(mutant)
                run = subprocess.run(["swift", "test", "--filter", test_filter], cwd=ROOT,
                                     capture_output=True, text=True)
                out = run.stdout + run.stderr
                if run.returncode == 0:
                    verdict = "SURVIVED"
                elif "Executed" not in out:
                    verdict = "BUILD"
                else:
                    failed = sorted(set(re.findall(r"-\[TokesTests\.\w+ (\w+)\]' failed", out)))
                    verdict = f"RED ({len(failed)}): " + ", ".join(failed[:3])
            finally:
                restore()
        results.append((name, verdict))
        print(f"{verdict.split(' ')[0]:9} {name}" + (f"  -> {verdict}" if verdict.startswith("RED") else ""),
              flush=True)

    clean = subprocess.run(["git", "diff", "--quiet", "--"] + files, cwd=ROOT).returncode == 0
    not_red = [(n, v) for n, v in results if not v.startswith("RED")]
    print(f"\n{len(results) - len(not_red)} of {len(results)} mutations turned a test red.")
    for name, verdict in not_red:
        print(f"  {verdict}: {name}")
    print("source restored: git diff is clean" if clean
          else "WARNING: git diff is NOT clean for the mutated files - inspect before doing anything else")
    return 0 if not not_red and clean else 1


if __name__ == "__main__":
    sys.exit(main())
