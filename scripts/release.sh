#!/bin/bash
# Packages a distributable release zip of Tokes.app.
#
# Usage:
#   scripts/release.sh           # ad-hoc signed, for a local zip
#   scripts/release.sh --dist    # Developer ID signed, notarized, stapled
#
# --dist takes no arguments and no secrets, the same way the old App Store
# pipeline did: the Developer ID identity is discovered in the login keychain,
# and notarization authenticates with the App Store Connect API key named in
# packaging/appstore/asc-credentials.env (git-ignored; see the .example) or in
# the environment (ASC_KEY_ID / ASC_ISSUER_ID / ASC_P8 — how scripts/publish.sh
# passes it into its clean export of the tag, which has no credentials file).
# Overrides, for a keychain with more than one candidate or a notarytool
# keychain profile:
#   --sign "Developer ID Application: Name (TEAMID)"
#   --notarize <notarytool-keychain-profile>
#
# Produces build/Tokes-<version>.zip and prints its sha256. An ad-hoc zip
# works on the machine that built it and is Gatekeeper-blocked everywhere
# else, so only a --dist zip belongs behind the Homebrew cask —
# scripts/cask.sh refuses to stamp anything else.
set -euo pipefail
cd "$(dirname "$0")/.."

CREDS=packaging/appstore/asc-credentials.env
# Environment wins over the file, so publish.sh can inject without one.
ENV_KEY_ID="${ASC_KEY_ID:-}"; ENV_ISSUER_ID="${ASC_ISSUER_ID:-}"; ENV_P8="${ASC_P8:-}"
# shellcheck disable=SC1090
[[ -f "$CREDS" ]] && source "$CREDS"
KEY_ID="${ENV_KEY_ID:-${ASC_KEY_ID:-}}"
ISSUER_ID="${ENV_ISSUER_ID:-${ASC_ISSUER_ID:-}}"
P8="${ENV_P8:-${ASC_P8:-}}"

DIST=""
SIGN_IDENTITY=""
NOTARIZE_PROFILE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dist) DIST=1; shift ;;
        --sign) SIGN_IDENTITY="$2"; shift 2 ;;
        --notarize) NOTARIZE_PROFILE="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

die() { echo "error: $*" >&2; exit 1; }

# --sign or --notarize alone still mean a distribution build.
[[ -n "$SIGN_IDENTITY" || -n "$NOTARIZE_PROFILE" ]] && DIST=1

if [[ -n "$DIST" ]]; then
    if [[ -z "$SIGN_IDENTITY" ]]; then
        # awk reads all of its input. Never `grep -q` or `head -1` here: under
        # pipefail an early-exiting consumer SIGPIPEs the producer and the
        # pipeline reports failure on a match (the exit-141 trap in CLAUDE.md).
        CANDIDATES=$(security find-identity -v -p codesigning \
            | awk -F'"' '/"Developer ID Application: /{print $2}' | sort -u)
        COUNT=$(printf '%s' "$CANDIDATES" | awk 'NF{n++} END{print n+0}')
        [[ "$COUNT" -eq 1 ]] || die \
"expected exactly one Developer ID Application identity in the keychain, found $COUNT.
Pass --sign \"Developer ID Application: Name (TEAMID)\" to choose."
        SIGN_IDENTITY="$CANDIDATES"
    fi
    if [[ -z "$NOTARIZE_PROFILE" ]]; then
        [[ -n "$KEY_ID" && -n "$ISSUER_ID" && -n "$P8" ]] || die \
"no notarization credentials. Fill in $CREDS (see $CREDS.example),
export ASC_KEY_ID / ASC_ISSUER_ID / ASC_P8, or pass --notarize <keychain-profile>."
        [[ -f "$P8" ]] || die "API key file not found: $P8"
    fi
fi

./scripts/build.sh

APP=build/Tokes.app
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' scripts/Info.plist)
ZIP="build/Tokes-$VERSION.zip"

if [[ -n "$DIST" ]]; then
    # Hardened runtime and a secure timestamp are both notarization
    # requirements. No entitlements: Tokes is unsandboxed and needs none.
    codesign --force --options runtime --timestamp -s "$SIGN_IDENTITY" "$APP"
    codesign --verify --strict "$APP"
fi

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ -n "$DIST" ]]; then
    if [[ -n "$NOTARIZE_PROFILE" ]]; then
        NOTARY_AUTH=(--keychain-profile "$NOTARIZE_PROFILE")
    else
        NOTARY_AUTH=(--key "$P8" --key-id "$KEY_ID" --issuer "$ISSUER_ID")
    fi
    xcrun notarytool submit "$ZIP" "${NOTARY_AUTH[@]}" --wait
    # Stapling is the proof: it fails unless Apple actually issued a ticket,
    # whatever `submit --wait` exited with. Then re-zip, because the ticket is
    # attached to the bundle and the zip above predates it.
    xcrun stapler staple "$APP"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    # What Gatekeeper will say on someone else's Mac.
    spctl --assess --type execute -vv "$APP"
fi

echo ""
if [[ -n "$DIST" ]]; then
    echo "Release artifact: $ZIP (Developer ID signed, notarized, stapled)"
else
    echo "Release artifact: $ZIP (AD-HOC signed: Gatekeeper blocks it on other Macs)"
fi
shasum -a 256 "$ZIP"
