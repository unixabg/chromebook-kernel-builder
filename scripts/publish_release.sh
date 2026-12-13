#!/usr/bin/env bash
# =============================================================================
# publish_release.sh
#
# Creates or updates a GitHub release with the gh CLI (preinstalled on
# GitHub-hosted runners). Used by the build workflows instead of a third-party
# release action, so every step that holds a write token is code in this repo.
#
#   - New tag: the release is created and the tag is placed on the head of
#     the branch that was built ($GITHUB_REF_NAME, e.g. next or main).
#     Not on $GITHUB_SHA directly: GitHub refuses (403) to create a release
#     on a SHA that changes workflow files unless a branch or tag already
#     points at it, and GITHUB_TOKEN never has the workflows permission.
#     The branch head is normally the built commit; if it moved during the
#     build, a warning says so.
#   - Existing tag: title, notes and flags are updated and files are uploaded
#     with --clobber, replacing assets of the same name. The workflows put the
#     run number in the tag (-r<run>), so this only happens when failed jobs of
#     the same build are re-run; a new build always gets a new release.
#
# Usage: publish_release.sh <tag> <title> <notes-file> <prerelease> <latest> <file>...
#   <prerelease>, <latest>: true or false
#
# Environment: GH_TOKEN, GITHUB_REPOSITORY, GITHUB_REF_NAME, GITHUB_SHA
# (set by Actions; GH_TOKEN must be passed to the step explicitly)
# =============================================================================

set -euo pipefail

if [[ $# -lt 6 ]]; then
  echo "Usage: $0 <tag> <title> <notes-file> <prerelease> <latest> <file>..." >&2
  exit 2
fi

TAG=$1
TITLE=$2
NOTES_FILE=$3
PRERELEASE=$4
LATEST=$5
shift 5

: "${GH_TOKEN:?GH_TOKEN is not set}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
: "${GITHUB_REF_NAME:?GITHUB_REF_NAME is not set}"
: "${GITHUB_SHA:?GITHUB_SHA is not set}"

for flag in "$PRERELEASE" "$LATEST"; do
  if [[ "$flag" != "true" && "$flag" != "false" ]]; then
    echo "ERROR: prerelease/latest must be true or false (got '$flag')" >&2
    exit 2
  fi
done

if [[ ! -f "$NOTES_FILE" ]]; then
  echo "ERROR: notes file not found: $NOTES_FILE" >&2
  exit 1
fi

for f in "$@"; do
  if [[ ! -f "$f" ]]; then
    echo "ERROR: release file not found: $f" >&2
    exit 1
  fi
done

echo "Release:    $TAG"
echo "Title:      $TITLE"
echo "Branch:     $GITHUB_REF_NAME"
echo "Built from: $GITHUB_SHA"
echo "Prerelease: $PRERELEASE  Latest: $LATEST"
echo "Files:      $#"

if gh release view "$TAG" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  echo "Release exists - updating it and replacing assets"
  gh release edit "$TAG" -R "$GITHUB_REPOSITORY" \
    --title "$TITLE" \
    --notes-file "$NOTES_FILE" \
    --prerelease="$PRERELEASE" \
    --latest="$LATEST"
  gh release upload "$TAG" -R "$GITHUB_REPOSITORY" --clobber "$@"
else
  HEAD_SHA=$(gh api "repos/$GITHUB_REPOSITORY/commits/$GITHUB_REF_NAME" --jq .sha 2>/dev/null || true)
  if [[ -n "$HEAD_SHA" && "$HEAD_SHA" != "$GITHUB_SHA" ]]; then
    echo "WARNING: $GITHUB_REF_NAME moved during the build; the tag will point at"
    echo "         $HEAD_SHA, not the built commit $GITHUB_SHA"
  fi
  gh release create "$TAG" -R "$GITHUB_REPOSITORY" \
    --target "$GITHUB_REF_NAME" \
    --title "$TITLE" \
    --notes-file "$NOTES_FILE" \
    --prerelease="$PRERELEASE" \
    --latest="$LATEST" \
    "$@"
fi

echo "Published: https://github.com/${GITHUB_REPOSITORY}/releases/tag/${TAG}"
