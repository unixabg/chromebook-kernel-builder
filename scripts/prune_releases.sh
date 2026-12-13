#!/usr/bin/env bash
# =============================================================================
# prune_releases.sh
#
# Deletes old kernel releases (and their tags) for one architecture.
# Retention is by age, so extra builds in a busy week do not push older
# weekly releases out:
#
#   - Main releases (tag starts with the kernel version, e.g.
#     6.18.34-chromebook-arm64-20261213-r48):
#       kept if built within KEEP_DAYS, and the newest KEEP_MIN are always
#       kept no matter how old.
#   - Branch and test releases (tag has a prefix, e.g. next-..., test-...):
#       kept if built within KEEP_DAYS_PRERELEASE.
#
# The build date is read from the tag (<8-digit-date>, optionally -r<run>).
# Tags that do not match this architecture's pattern are never touched.
#
# Usage: prune_releases.sh <x86_64|arm64|armhf>
#
# Environment:
#   GH_TOKEN, GITHUB_REPOSITORY   set by Actions (pass GH_TOKEN explicitly)
#   KEEP_DAYS             default 56 (8 weeks)
#   KEEP_MIN              default 6
#   KEEP_DAYS_PRERELEASE  default 14
#   DRY_RUN               true = only list what would be deleted
# =============================================================================

set -euo pipefail

ARCH=${1:-}
case "$ARCH" in
  x86_64) TAG_PART="" ;;
  arm64)  TAG_PART="arm64-" ;;
  armhf)  TAG_PART="armhf-" ;;
  *) echo "Usage: $0 <x86_64|arm64|armhf>" >&2; exit 2 ;;
esac

: "${GH_TOKEN:?GH_TOKEN is not set}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
KEEP_DAYS=${KEEP_DAYS:-56}
KEEP_MIN=${KEEP_MIN:-6}
KEEP_DAYS_PRERELEASE=${KEEP_DAYS_PRERELEASE:-14}
DRY_RUN=${DRY_RUN:-false}

for n in "$KEEP_DAYS" "$KEEP_MIN" "$KEEP_DAYS_PRERELEASE"; do
  if ! [[ "$n" =~ ^[0-9]+$ ]]; then
    echo "ERROR: KEEP_DAYS, KEEP_MIN and KEEP_DAYS_PRERELEASE must be numbers" >&2
    exit 2
  fi
done

CUTOFF=$(date -u -d "-${KEEP_DAYS} days" +%Y%m%d)
CUTOFF_PRE=$(date -u -d "-${KEEP_DAYS_PRERELEASE} days" +%Y%m%d)
PATTERN="-chromebook-${TAG_PART}([0-9]{8})(-r[0-9]+)?$"

echo "Pruning $ARCH releases in $GITHUB_REPOSITORY"
echo "  main:       keep built on/after $CUTOFF ($KEEP_DAYS days), and always the newest $KEEP_MIN"
echo "  next/test:  keep built on/after $CUTOFF_PRE ($KEEP_DAYS_PRERELEASE days)"
[[ "$DRY_RUN" == "true" ]] && echo "  DRY RUN - nothing will be deleted"

# Newest first, by creation time.
TAGS=$(gh release list -R "$GITHUB_REPOSITORY" --limit 1000 \
         --json tagName,createdAt -q 'sort_by(.createdAt) | reverse | .[].tagName')

main_seen=0 kept=0 deleted=0 failed=0
while read -r tag; do
  [[ -z "$tag" ]] && continue
  [[ "$tag" =~ $PATTERN ]] || continue
  built=${BASH_REMATCH[1]}

  if [[ "$tag" =~ ^[0-9] ]]; then
    main_seen=$((main_seen + 1))
    if (( main_seen <= KEEP_MIN )) || [[ "$built" > "$CUTOFF" || "$built" == "$CUTOFF" ]]; then
      kept=$((kept + 1)); echo "  keep    $tag"; continue
    fi
  else
    if [[ "$built" > "$CUTOFF_PRE" || "$built" == "$CUTOFF_PRE" ]]; then
      kept=$((kept + 1)); echo "  keep    $tag"; continue
    fi
  fi

  echo "  delete  $tag"
  [[ "$DRY_RUN" == "true" ]] && continue
  if gh release delete "$tag" -R "$GITHUB_REPOSITORY" -y; then
    deleted=$((deleted + 1))
    # Tag ref may already be gone (manual git tag deletion, or draft
    # releases which never create a ref) - don't fail on 422.
    gh api -X DELETE "repos/$GITHUB_REPOSITORY/git/refs/tags/$tag" >/dev/null 2>&1 \
      && echo "          tag deleted" || echo "          tag ref already absent"
  else
    failed=$((failed + 1))
    echo "          WARN: could not delete release $tag - continuing"
  fi
done <<< "$TAGS"

echo "Done - kept $kept, deleted $deleted, failed $failed"
