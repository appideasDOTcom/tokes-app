#!/bin/bash
# End-to-end proof that Tokes can update itself, against the real published
# release. Uses the network; never run from `swift test` or CI.
#
#   scripts/e2e-update.sh            # automatic, no clicks, no focus taken
#   scripts/e2e-update.sh --manual   # opens a real old-stamped Tokes for you
#                                    # to click through; cleans nothing up
#
# What the automatic run proves, in the real conditions an update happens in:
#
#   1. A scratch Tokes.app stamped as version 99.0.0 asks GitHub and is told
#      it is up to date - and is left exactly as it was.
#   2. The same bundle stamped as 0.0.1 is offered the latest release,
#      downloads it, verifies it (size, sha256, Developer ID team + Apple
#      notarization), replaces ITS OWN RUNNING BUNDLE with it, starts the
#      relauncher and exits.
#   3. Afterwards, checked by this script with tools that share no code with
#      the app: the bundle at that path is the published version, satisfies
#      the release requirement, passes Gatekeeper, and is RUNNING - the
#      relauncher really did bring the new copy up.
#
# The scratch bundle's executable is scripts/e2e-update/main.swift compiled
# with every app source: the production UpdateModel / GitHubReleaseClient /
# UpdateInstaller / CodeSignature / Relauncher with nothing stubbed, driven
# the way the Settings buttons drive them. The buttons themselves are covered
# by UpdateViewTests; pressing them from a script needs Accessibility
# permission, which is what --manual is for.
#
# Side effects, all deliberate: one anonymous request to api.github.com and
# one download per run; the freshly installed REAL Tokes runs for a few
# seconds from a temp directory (a second menu bar item appears, and it polls
# once with this Mac's real credentials) before this script quits it. The
# scratch bundle uses its own bundle id until it is replaced, so nothing here
# writes to the installed app's preferences.
#
# Stay ASCII in this file and never pipe into an early-exiting consumer under
# pipefail (CLAUDE.md).
set -euo pipefail
cd "$(dirname "$0")/.."

MANUAL=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --manual) MANUAL=1; shift ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

REPO=appideasDOTcom/tokes-app
E2E_ID=com.appideas.tokes.e2e-update
# Deliberately a second copy of CodeSignature.releaseRequirement: this check
# must not depend on the code under test.
REQUIREMENT='anchor apple generic and identifier "com.appideas.tokes" and certificate leaf[subject.OU] = "636YZVZ34J" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and notarized'

fail() { echo "FAIL: $*" >&2; exit 1; }
step() { echo ""; echo "== $*"; }
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist"; }
id_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"; }
stamp() {  # stamp <app> <version>: restamp and re-sign ad hoc
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $2" "$1/Contents/Info.plist"
    codesign --force -s - "$1" 2>/dev/null
}

# Two steps on purpose. Folded into one - WORK=$(cd "$(mktemp ...)" && pwd -P) -
# a failed mktemp leaves `cd ""`, which stays put, and WORK becomes the
# repository: the cleanup trap would then delete the checkout.
WORK=$(mktemp -d -t tokes-e2e-update)
[[ -n "$WORK" && -d "$WORK" ]] || fail "mktemp gave no directory"
# pwd -P: the relaunched process reports the canonical path, and mktemp hands
# out one under the /var -> /private/var symlink.
WORK=$(cd "$WORK" && pwd -P)
case "$WORK" in
    */tokes-e2e-update.*) ;;
    *) fail "refusing to work in $WORK" ;;
esac
APP="$WORK/Applications/Tokes.app"
BIN="$APP/Contents/MacOS/Tokes"
mkdir -p "$APP/Contents/MacOS"

# ------------------------------------------------------------- manual mode --
if [[ -n "$MANUAL" ]]; then
    step "Building the real app and stamping a copy as 0.0.1"
    ./scripts/build.sh >/dev/null
    rm -rf "$APP"
    cp -R build/Tokes.app "$APP"
    stamp "$APP" 0.0.1
    open -n "$APP"
    cat <<MSG

A real Tokes that believes it is version 0.0.1 is now running from
  $APP
(a second menu bar item, beside your installed one). To see the update work:
  1. Hover its menu bar item: the popover says a newer Tokes is available.
  2. Click "Update...", then "Install and Relaunch" in Settings.
  3. It restarts as the published release. Check with:
       /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"
Quit it from its popover when done; delete $WORK afterwards.
MSG
    exit 0
fi

RELAUNCHED=""
cleanup() {
    [[ -n "$RELAUNCHED" ]] && kill "$RELAUNCHED" 2>/dev/null || true
    defaults delete "$E2E_ID" >/dev/null 2>&1 || true
    # Only ever the directory mktemp made (checked above), never a guess.
    case "$WORK" in
        */tokes-e2e-update.*) rm -rf "$WORK" ;;
    esac
}
trap cleanup EXIT

# ------------------------------------------------------------------ build --
step "Building the scratch app (production update code, e2e entry point)"
SRC=$(ls Sources/Tokes/*.swift Sources/Tokes/Views/*.swift | grep -v 'Sources/Tokes/main.swift')
# shellcheck disable=SC2086
swiftc -o "$BIN" $SRC scripts/e2e-update/main.swift 2> "$WORK/swiftc.log" \
    || { cat "$WORK/swiftc.log" >&2; fail "the e2e harness did not compile"; }
cp scripts/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $E2E_ID" "$APP/Contents/Info.plist"
echo "ok: $APP"

# What GitHub says is latest, asked independently of the app.
latest_release() {
    curl -fsSL -H 'Accept: application/vnd.github+json' -H 'Cache-Control: no-cache' \
        "https://api.github.com/repos/$REPO/releases/latest" \
        | awk -F'"' '/"tag_name":/{print $4}' | awk 'NR==1' | sed 's/^v//'
}
LATEST=$(latest_release) || fail "could not reach the GitHub API"
[[ -n "$LATEST" ]] || fail "could not read the latest release tag"
echo "ok: latest published release is $LATEST (as an anonymous client sees it right now)"

# ------------------------------------------------- 1. already up to date --
step "A copy newer than the latest release is told it is up to date"
stamp "$APP" 99.0.0
# After stamping: re-signing rewrites the signature embedded in the executable.
HARNESS_SHA=$(shasum -a 256 "$BIN" | awk '{print $1}')
"$BIN" expect-current > "$WORK/current.log" 2>&1 \
    || { sed 's/^/    /' "$WORK/current.log" >&2; fail "the up-to-date run failed"; }
sed 's/^/    /' "$WORK/current.log"
[[ "$(version_of "$APP")" == "99.0.0" && "$(id_of "$APP")" == "$E2E_ID" ]] \
    || fail "an up-to-date copy was modified"
[[ "$(shasum -a 256 "$BIN" | awk '{print $1}')" == "$HARNESS_SHA" ]] \
    || fail "an up-to-date copy's executable changed"
echo "ok: nothing offered, bundle untouched"

# ------------------------------------------------------ 2. real update --
step "A copy older than the latest release updates itself"
stamp "$APP" 0.0.1
HARNESS_SHA=$(shasum -a 256 "$BIN" | awk '{print $1}')
"$BIN" expect-update > "$WORK/update.log" 2>&1 &
HARNESS_PID=$!
STATUS=0
wait "$HARNESS_PID" || STATUS=$?
sed 's/^/    /' "$WORK/update.log"
[[ "$STATUS" -eq 0 ]] || fail "the updating copy exited $STATUS instead of quitting cleanly"
[[ "$(grep -c '^terminating$' "$WORK/update.log")" -eq 1 ]] \
    || fail "the copy exited without reaching the relaunch step"

# ------------------------------------------- 3. independent verification --
step "Verifying what is now at $APP"
INSTALLED=$(version_of "$APP")
# GitHub lets an anonymous client cache "latest" for a minute, and the app
# bypasses that cache where plain curl may not. Run straight after a publish
# - which is exactly when the release procedure runs this - the app can see
# the new release while this script is still told about the old one. That
# once failed a run in which the update had worked. So ask again, through the
# cache window, before calling a mismatch a failure.
for _ in $(seq 1 9); do
    [[ "$INSTALLED" == "$LATEST" ]] && break
    echo "  installed $INSTALLED, but GitHub told this script latest is $LATEST; asking again in 10 s"
    sleep 10
    LATEST=$(latest_release || echo "$LATEST")
done
[[ "$INSTALLED" == "$LATEST" ]] || fail "the bundle is version $INSTALLED, expected $LATEST"
echo "ok: version $INSTALLED (was 0.0.1)"
[[ "$(id_of "$APP")" == "com.appideas.tokes" ]] || fail "the bundle id is $(id_of "$APP")"
[[ "$(shasum -a 256 "$BIN" | awk '{print $1}')" != "$HARNESS_SHA" ]] \
    || fail "the executable is still the scratch one"
codesign --verify --strict --all-architectures -R="$REQUIREMENT" "$APP" \
    || fail "the installed bundle does not satisfy the release requirement"
echo "ok: signed by team 636YZVZ34J and notarized"
ASSESS=$(spctl --assess --type execute -vv "$APP" 2>&1) || fail "Gatekeeper rejects it: $ASSESS"
echo "ok: Gatekeeper: $(printf '%s\n' "$ASSESS" | awk -F= '/^source=/{print $2}')"
LEFT=$(ls "$WORK/Applications" | awk 'END{print NR}')
[[ "$LEFT" -eq 1 ]] || fail "leftovers beside the bundle: $(ls "$WORK/Applications" | tr '\n' ' ')"
echo "ok: nothing left beside the bundle"

# The relauncher waits for the old process to go, then opens the new one.
for _ in $(seq 1 60); do
    RELAUNCHED=$(pgrep -f "^$BIN" | awk 'NR==1' || true)
    [[ -n "$RELAUNCHED" && "$RELAUNCHED" != "$HARNESS_PID" ]] && break
    RELAUNCHED=""
    sleep 0.5
done
[[ -n "$RELAUNCHED" ]] || fail "the new copy was never relaunched"
sleep 2
kill -0 "$RELAUNCHED" 2>/dev/null || fail "the relaunched copy (pid $RELAUNCHED) did not stay up"
echo "ok: relaunched as pid $RELAUNCHED and still running after 2 s"

echo ""
echo "PASS: 0.0.1 -> $LATEST, verified, swapped in place and relaunched"
