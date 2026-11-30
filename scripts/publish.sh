#!/bin/bash
# Everything a release needs after the operator has pushed the tag.
#
#   scripts/publish.sh               # tap from TOKES_TAP_DIR (see below)
#   scripts/publish.sh --tap DIR
#
# The division of labour is fixed: the operator commits, tags and pushes; this
# does the rest and never runs a git write. In order:
#
#   1. Refuse unless v<version> exists locally and the remote has it at the
#      same commit. The build is made from a pristine export of that tag, so
#      the state of the working tree - dirty, or already past the tag - never
#      reaches the release.
#   2. Wait for the tag's CI run and require it to pass. CI creates the GitHub
#      release and attaches an ad-hoc zip; uploading before it finishes loses,
#      because CI clobbers the asset with its own.
#   3. Export the tag to a scratch directory and run its scripts/release.sh
#      --dist there: Developer ID sign, notarize, staple.
#   4. Replace the release asset with the notarized zip and rewrite the notes
#      to carry its sha256.
#   5. scripts/cask.sh: download the published asset back, prove it is the
#      notarized zip, and stamp Casks/tokes.rb in the tap.
#
# What is left for the operator afterwards is one thing: commit and push the
# tap. Safe to re-run - every step replaces rather than appends.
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

while [[ $# -gt 0 ]]; do
    case "$1" in
        --tap) TAP="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

die() { echo "error: $*" >&2; exit 1; }
step() { echo ""; echo "== $*"; }

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' scripts/Info.plist)
TAG="v$VERSION"
ZIP="build/Tokes-$VERSION.zip"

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

# ------------------------------------------------------------------- 2. CI --
step "Waiting for the CI run of $TAG"
RUN_ID=""
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    RUN_ID=$(gh run list -R "$REPO" --branch "$TAG" --event push --limit 10 \
        --json databaseId,headSha \
        --jq "[.[] | select(.headSha == \"$TAG_SHA\")][0].databaseId // empty")
    [[ -n "$RUN_ID" ]] && break
    sleep 10   # the run can take a moment to appear after the push
done
[[ -n "$RUN_ID" ]] || die "no CI run found for $TAG at ${TAG_SHA:0:7} after 2 minutes."
gh run watch "$RUN_ID" -R "$REPO" --exit-status --interval 15 >/dev/null || die \
"the CI run for $TAG did not pass: gh run view $RUN_ID -R $REPO --log-failed
Nothing was published."
echo "ok: run $RUN_ID passed"
gh release view "$TAG" -R "$REPO" >/dev/null 2>&1 || die \
"CI passed but there is no $TAG release. Do not create one by hand (CLAUDE.md);
look at the run's publish step."

# ---------------------------------------------------------------- 3. build --
step "Building, signing and notarizing $VERSION from a clean export of $TAG"
[[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -n "${ASC_P8:-}" ]] || die \
"no notarization credentials in $CREDS (see $CREDS.example)."
WORK=$(mktemp -d -t tokes-publish)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/src"
git archive "$TAG" | tar -x -C "$WORK/src"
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

# --------------------------------------------------------------- 4. upload --
step "Replacing the release asset"
gh release upload "$TAG" "$ZIP" -R "$REPO" --clobber
gh release edit "$TAG" -R "$REPO" --title "Tokes $TAG" \
    --notes "Developer ID signed and notarized. Cask sha256: \`$SHA\`" >/dev/null
echo "ok: uploaded and notes updated"

# ----------------------------------------------------------------- 5. cask --
step "Stamping the cask from the published asset"
# The CDN can serve the previous asset for a few seconds after a clobber. The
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
