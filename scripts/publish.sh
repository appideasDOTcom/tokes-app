#!/bin/bash
# Everything a release needs after the operator has pushed the tag.
#
#   scripts/publish.sh               # tap from TOKES_TAP_DIR (see below)
#   scripts/publish.sh --tap DIR
#   scripts/publish.sh --check       # steps 1-2 only: publishes nothing
#   scripts/publish.sh --force       # re-publish a version that is already out
#
# The division of labour is fixed: the operator commits, tags and pushes; this
# does the rest and never runs a git write. CI is not involved - it only runs
# the tests on branch pushes and pull requests. In order:
#
#   1. Refuse unless v<version> exists locally and the remote has it at the
#      same commit, and unless that version is not already published.
#   2. Export the tag to a scratch directory and run its test suite there. The
#      release is built from that export, so the state of the working tree -
#      dirty, or already past the tag - never reaches it, and a red suite
#      stops the release before anything is signed.
#   3. Run the export's scripts/release.sh --dist: Developer ID sign,
#      notarize, staple.
#   4. Create the v<version> GitHub release with the notarized zip attached
#      (or, with --force, replace the zip on the existing one) and write the
#      sha256 into its notes.
#   5. scripts/cask.sh: download the published asset back, prove it is the
#      notarized zip, and stamp Casks/tokes.rb in the tap.
#
# What is left for the operator afterwards is one thing: commit and push the
# tap.
#
# Re-publishing is refused by default because it is never free: a rebuild has
# a new sha256, so the cask already in the tap stops matching the moment the
# asset is replaced, and stays wrong until the tap is pushed again.
#
# The tap checkout comes from --tap, else TOKES_TAP_DIR in the environment,
# else TOKES_TAP_DIR in packaging/appstore/asc-credentials.env (the git-ignored
# local settings file release.sh already reads).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=appideasDOTcom/tokes-app
CREDS=packaging/appstore/asc-credentials.env
ENV_TAP="${TOKES_TAP_DIR:-}"
# shellcheck disable=SC1090
[[ -f "$CREDS" ]] && source "$CREDS"
TAP="${ENV_TAP:-${TOKES_TAP_DIR:-}}"

CHECK=""
FORCE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --tap) TAP="$2"; shift 2 ;;
        --check) CHECK=1; shift ;;
        --force) FORCE=1; shift ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

die() { echo "error: $*" >&2; exit 1; }
step() { echo ""; echo "== $*"; }

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' scripts/Info.plist)
TAG="v$VERSION"
ZIP="build/Tokes-$VERSION.zip"
ASSET="Tokes-$VERSION.zip"

[[ -n "$TAP" ]] || die "no tap directory. Pass --tap DIR or set TOKES_TAP_DIR."
[[ -d "$TAP/Casks" ]] || die "$TAP has no Casks/ directory - is it the tap checkout?"

# ---------------------------------------------------------------- 1. state --
step "Checking $TAG"
TAG_SHA=$(git rev-parse -q --verify "$TAG^{commit}" || true)
[[ -n "$TAG_SHA" ]] || die \
"no local tag $TAG. scripts/Info.plist says $VERSION, so the tag to create is:
    git tag $TAG && git push origin $TAG"
TAGGED_VERSION=$(git show "$TAG:scripts/Info.plist" \
    | awk '/CFBundleShortVersionString/{getline; gsub(/.*<string>|<\/string>.*/, ""); print}')
[[ "$TAGGED_VERSION" == "$VERSION" ]] || die \
"$TAG's own Info.plist says $TAGGED_VERSION, not $VERSION. The tag is on the wrong commit."
# The peeled line (^{}) is the commit an annotated tag points at; a lightweight
# tag has only the plain line. awk reads everything - no early exit under pipefail.
REMOTE_SHA=$(git ls-remote --tags origin "$TAG" "$TAG^{}" \
    | awk '{sha=$1} /\^\{\}$/ {peeled=$1} END {print (peeled != "" ? peeled : sha)}')
[[ -n "$REMOTE_SHA" ]] || die "$TAG is not on the remote yet: git push origin $TAG"
[[ "$REMOTE_SHA" == "$TAG_SHA" ]] || die \
"the remote's $TAG points at ${REMOTE_SHA:0:7} but the local one at ${TAG_SHA:0:7}."
echo "ok: $TAG = ${TAG_SHA:0:7}, pushed"

# Is this version already out? "Yes" means the release exists and carries the
# zip. A release with no zip (v1.4.2 is one) is not published, just created.
RELEASE_EXISTS=""
PUBLISHED=""
if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
    RELEASE_EXISTS=1
    PUBLISHED=$(gh release view "$TAG" -R "$REPO" --json assets \
        --jq "[.assets[] | select(.name == \"$ASSET\")] | length")
    [[ "$PUBLISHED" == "0" ]] && PUBLISHED=""
fi
if [[ -n "$PUBLISHED" && -z "$FORCE" && -z "$CHECK" ]]; then
    die \
"$TAG is already published with $ASSET attached.
Re-publishing rebuilds it, which changes its sha256: the cask in the tap stops
matching as soon as the asset is replaced, until the tap is pushed again. If
that is really what you want, run: scripts/publish.sh --force
For a new release, bump the version in scripts/Info.plist and tag that."
fi
if [[ -n "$PUBLISHED" ]]; then
    echo "note: $TAG is already published"
else
    echo "ok: $TAG is not published yet"
fi

# ---------------------------------------------------------------- 2. tests --
step "Testing a clean export of $TAG"
WORK=$(mktemp -d -t tokes-publish)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/src"
git archive "$TAG" | tar -x -C "$WORK/src"
if ! (cd "$WORK/src" && ./scripts/test.sh) > "$WORK/test.log" 2>&1; then
    # The failures, then the tail: a red XCTest run buries them mid-log.
    awk '/error: -\[|: error:|with [1-9][0-9]* failure/' "$WORK/test.log" | tail -30 >&2
    tail -5 "$WORK/test.log" >&2
    die "the test suite failed on $TAG. Nothing was built or published."
fi
echo "ok: $(awk '/Executed [0-9]+ tests/{line=$0} END{sub(/^[ \t]+/, "", line); print line}' "$WORK/test.log")"

if [[ -n "$CHECK" ]]; then
    echo ""
    echo "--check: $TAG passes the pre-publish checks. Nothing was built, uploaded or stamped."
    exit 0
fi

# ---------------------------------------------------------------- 3. build --
step "Building, signing and notarizing $VERSION"
[[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -n "${ASC_P8:-}" ]] || die \
"no notarization credentials in $CREDS (see $CREDS.example)."
# The export has no git-ignored credentials file, so hand the key over in the
# environment, which release.sh prefers anyway.
if ! (cd "$WORK/src" && ASC_KEY_ID="$ASC_KEY_ID" ASC_ISSUER_ID="$ASC_ISSUER_ID" ASC_P8="$ASC_P8" \
        ./scripts/release.sh --dist) > "$WORK/release.log" 2>&1; then
    tail -25 "$WORK/release.log" >&2
    die "scripts/release.sh --dist failed (log tail above). Nothing was uploaded."
fi
mkdir -p build
cp "$WORK/src/$ZIP" "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | awk '{print $1}')
echo "ok: $ZIP  sha256 $SHA"

# -------------------------------------------------------------- 4. release --
NOTES="Developer ID signed and notarized. Cask sha256: \`$SHA\`"
if [[ -n "$RELEASE_EXISTS" ]]; then
    step "Replacing the zip on the existing $TAG release"
    gh release upload "$TAG" "$ZIP" -R "$REPO" --clobber
    gh release edit "$TAG" -R "$REPO" --title "Tokes $TAG" --notes "$NOTES" >/dev/null
else
    step "Creating the $TAG release"
    # --verify-tag: never let gh create the tag. The tag is the operator's, and
    # step 1 already proved it is on the remote at the commit that was built.
    gh release create "$TAG" "$ZIP" -R "$REPO" --verify-tag \
        --title "Tokes $TAG" --notes "$NOTES" >/dev/null
fi
echo "ok: $(gh release view "$TAG" -R "$REPO" --json url --jq .url)"

# ----------------------------------------------------------------- 5. cask --
step "Stamping the cask from the published asset"
# The CDN can serve the previous asset for a few seconds after a replace. The
# cask must carry the sha of what is published, so insist the two agree.
STAMPED=""
for attempt in 1 2 3 4 5 6; do
    if ./scripts/cask.sh --tap "$TAP" > "$WORK/cask.log" 2>&1; then
        STAMPED=$(awk -F'"' '/^  sha256 "/{print $2}' "$TAP/Casks/tokes.rb")
        [[ "$STAMPED" == "$SHA" ]] && break
    fi
    echo "  published asset is not the new zip yet (attempt $attempt); retrying"
    sleep 10
done
cat "$WORK/cask.log"
[[ "$STAMPED" == "$SHA" ]] || die \
"the published asset does not match the zip just uploaded
  uploaded : $SHA
  published: ${STAMPED:-<not stamped>}
Do not push the tap."

echo ""
echo "Released $TAG: $(gh release view "$TAG" -R "$REPO" --json url --jq .url)"
echo "Left for the operator: commit and push $TAP (Casks/tokes.rb)."
