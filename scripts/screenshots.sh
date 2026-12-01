#!/bin/bash
# Renders every app state, light and dark, into build/appstore/states/ — the
# raw material the designer composites marketing frames from, and what the
# visual-verify skill inspects.
#
#   scripts/screenshots.sh          (--states is accepted and ignored: it was
#                                    the flag for this mode when a second,
#                                    App Store screenshot mode existed)
#
# These drive the *real* StatusItemController, PopoverView and SettingsView —
# the harness compiles the app's own sources, it does not reimplement the UI.
#
# The data is synthetic (no RNG) and no real account usage is published.
# `now` is captured once per run, so every frame in a set shares one clock.
#
# Runs are NOT byte-identical across days: the chart's x-axis is
# `weekday(.abbreviated)`, so a set captured Tuesday carries different day labels
# from one captured Thursday. The values are the same; the labels shift. Capture
# a set in one run and do not mix frames between runs.
#
# The output keeps its alpha channel deliberately; see the header of
# packaging/appstore/screenshots/states/main.swift. The "appstore" in both
# paths is historical (the App Store listing was retired 2026-11-30) and kept
# because the designer's pipeline reads them.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

HARNESS=packaging/appstore/screenshots/states/main.swift
OUTDIR="$ROOT/build/appstore/states"
WORK=$(mktemp -d -t tokes-shots)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUTDIR"

# The harness is compiled into an .app bundle rather than run loose: SettingsView
# reads CFBundleShortVersionString from Bundle.main, and a bare executable has
# none — the footer would read "Tokes dev" in a published frame.
APP="$WORK/ScreenshotGen.app"
mkdir -p "$APP/Contents/MacOS"

# bash -c, because zsh does not word-split $SRC and swiftc would receive every
# filename as a single argument. The grep is "error:", not "^error:": swiftc
# prefixes a diagnostic with "file:line:col: ", so an anchored pattern let a
# failed compile through to a baffling "ScreenshotGen: No such file".
bash -c 'SRC=$(ls Sources/Tokes/*.swift Sources/Tokes/Views/*.swift | grep -v "Sources/Tokes/main.swift"); \
    swiftc -O -o "'"$APP"'/Contents/MacOS/ScreenshotGen" \
        $SRC '"$HARNESS"'' 2>&1 | grep -E "error:" && exit 1

/usr/bin/python3 - "$APP/Contents/Info.plist" <<'PY'
import plistlib, sys
d = plistlib.load(open('scripts/Info.plist', 'rb'))
d['CFBundleExecutable'] = 'ScreenshotGen'
d['CFBundleIdentifier'] = 'com.appideas.tokes.screenshotgen'
plistlib.dump(d, open(sys.argv[1], 'wb'))
PY

rm -f "$OUTDIR"/*.png
OUT="$OUTDIR" "$APP/Contents/MacOS/ScreenshotGen"

# The harness gets its own defaults domain from its bundle id; don't leave it
# behind. It must go through `defaults delete`, NOT rm on the plist: cfprefsd
# holds the domain in memory and rewrites the file after an unlink, so the rm
# silently loses and the domain survives every run. Read back to prove it.
# Count KEYS, not whether the read succeeds: after a delete, cfprefsd leaves an
# empty plist behind and `defaults read` prints "{ }" and exits 0, which made
# this warn on every clean run (seen 2026-11-30). grep -c, not grep -q, per
# CLAUDE.md's pipefail note; `|| true` because grep -c exits 1 on a count of 0.
defaults delete com.appideas.tokes.screenshotgen 2>/dev/null || true
LEFT=$(defaults read com.appideas.tokes.screenshotgen 2>/dev/null | grep -c " = " || true)
if [ "${LEFT:-0}" -gt 0 ]; then
    echo "warning: harness defaults domain survived cleanup ($LEFT keys)" >&2
fi

echo ""
echo "Screenshots in $OUTDIR"
