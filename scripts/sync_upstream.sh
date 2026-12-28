#!/bin/bash
# Copyright (c) 2026 Axina Group Inc. Created by Daniel Brody. All rights reserved.
#
# Sync AXERP version-16 with an upstream ERPNext release tag.
#
#   scripts/sync_upstream.sh [<upstream-tag>|latest] [--auto-resolve-brand-only] [--push]
#   scripts/sync_upstream.sh <upstream-tag> --finish     # after resolving conflicts by hand
#
# With no tag or 'latest', selects the highest stable v16.X.Y tag from frappe/erpnext.
#
# What it does:
#   1. Fetches the upstream tag from frappe/erpnext (adds the 'upstream' remote if missing).
#   2. Creates sync/upstream-<tag> from origin/version-16 and merges the tag.
#   3. Conflicts: with --auto-resolve-brand-only, files whose AXERP side is
#      only branding are taken from upstream; anything else stops the script.
#   4. Bumps ARG ERPNEXT_VERSION, re-applies the rebrand, formats the
#      rebranded Python files (ruff 0.2.0, the version pinned in pre-commit),
#      verifies the integrations module, and prepends the changelog entry.
#   5. Commits once on the sync branch and tags <tag>-axerp locally.
#   6. With --push, pushes the sync branch and tag (never force).
#
# It never touches version-16 or main, never force-pushes, and never merges.

set -euo pipefail

usage() {
  echo "usage: $0 [<upstream-tag>|latest] [--auto-resolve-brand-only] [--push] [--finish]" >&2
  exit 2
}

UPSTREAM_TAG="latest"
if [ $# -gt 0 ] && [[ "$1" != --* ]]; then
  UPSTREAM_TAG="$1"
  shift
fi
AUTO_RESOLVE=0; PUSH=0; FINISH=0
for arg in "$@"; do
  case "$arg" in
    --auto-resolve-brand-only) AUTO_RESOLVE=1 ;;
    --push) PUSH=1 ;;
    --finish) FINISH=1 ;;
    *) usage ;;
  esac
done

if [ "$UPSTREAM_TAG" != "latest" ] && ! [[ "$UPSTREAM_TAG" =~ ^v16\.[0-9]+\.[0-9]+$ ]]; then
  echo "❌ upstream tag must look like v16.X.Y, got: $UPSTREAM_TAG" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
HELPERS="$ROOT/scripts/sync_upstream_helpers.py"
AXERP_TAG="${UPSTREAM_TAG}-axerp"
BRANCH="sync/upstream-${UPSTREAM_TAG}"
CONFLICTS_FILE="$(git rev-parse --git-dir)/sync-upstream-conflicts.txt"
TODAY="$(date +%F)"

command -v python3 >/dev/null || { echo "❌ python3 is required" >&2; exit 1; }

finish() {
  local old_tag
  old_tag="$(sed -n 's/^ARG ERPNEXT_VERSION=\(v16\.[0-9.]*\)$/\1/p' docker/Dockerfile)"

  echo "🔧 Bumping Dockerfile ERPNEXT_VERSION..."
  python3 "$HELPERS" bump-dockerfile "$UPSTREAM_TAG"

  echo "✨ Re-applying AXERP rebrand..."
  git add -A
  python3 scripts/smart_rename.py

  # The rebrand can push rebranded lines past ruff's line length (e.g. the
  # AXERPTestSuite decorators). Format only the files the rebrand changed.
  if command -v uvx >/dev/null; then
    echo "🎨 Formatting rebranded Python files (ruff 0.2.0)..."
    mapfile -t rebranded < <(git diff --name-only -- '*.py')
    if [ "${#rebranded[@]}" -gt 0 ]; then
      uvx ruff@0.2.0 format "${rebranded[@]}"
    fi
  else
    echo "⚠️  uvx not found; skipping ruff format. Run 'uvx ruff@0.2.0 format' on rebranded .py files before merging."
  fi

  echo "🛡️  Verifying integrations module naming..."
  python3 "$HELPERS" verify

  echo "📝 Writing changelog entry..."
  python3 "$HELPERS" changelog "$UPSTREAM_TAG" "$TODAY" "$CONFLICTS_FILE" "$old_tag"

  git add -A
  git commit -q -m "chore: merge upstream ${UPSTREAM_TAG} and apply AXERP branding"
  git tag -f "$AXERP_TAG" >/dev/null
  rm -f "$CONFLICTS_FILE"
  echo "✅ Committed $(git rev-parse --short HEAD) on $(git branch --show-current), tagged $AXERP_TAG (local)"

  if [ "$PUSH" -eq 1 ]; then
    echo "🚀 Pushing $BRANCH and $AXERP_TAG (no force)..."
    git push -u origin "$BRANCH"
    git push origin "refs/tags/$AXERP_TAG"
  else
    echo "Not pushed. Re-run with --push, or push yourself:"
    echo "  git push -u origin $BRANCH"
    echo "  git push origin refs/tags/$AXERP_TAG"
  fi
}

if [ "$FINISH" -eq 1 ]; then
  [ "$UPSTREAM_TAG" != "latest" ] || { echo "❌ --finish requires an explicit upstream tag." >&2; exit 2; }
  git rev-parse -q --verify MERGE_HEAD >/dev/null || { echo "❌ No merge in progress on $(git branch --show-current)." >&2; exit 1; }
  if [ -n "$(git diff --name-only --diff-filter=U)" ]; then
    echo "❌ Unresolved conflicts remain:" >&2
    git diff --name-only --diff-filter=U >&2
    exit 1
  fi
  if [ ! -f "$CONFLICTS_FILE" ]; then : > "$CONFLICTS_FILE"; fi
  finish
  exit 0
fi

# ---- Clean start ---------------------------------------------------------
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "❌ Working tree has uncommitted changes. Commit or stash them first." >&2
  exit 1
fi
if git rev-parse -q --verify "refs/heads/$BRANCH" >/dev/null; then
  echo "❌ Branch $BRANCH already exists. Delete it or choose another tag." >&2
  exit 1
fi

# ---- Fetch ---------------------------------------------------------------
if ! git remote get-url upstream >/dev/null 2>&1; then
  echo "➕ Adding upstream remote (frappe/erpnext)..."
  git remote add upstream https://github.com/frappe/erpnext.git
fi
if [ "$UPSTREAM_TAG" = "latest" ]; then
  echo "🔎 Resolving latest stable ERPNext v16 release tag..."
  UPSTREAM_TAG="$(git ls-remote --tags --refs upstream 'refs/tags/v16.*' | awk '$2 ~ /^refs\/tags\/v16\.[0-9]+\.[0-9]+$/ { sub("refs/tags/", "", $2); print $2 }' | sort -V | tail -n 1)"
  if [ -z "$UPSTREAM_TAG" ]; then
    echo "❌ Could not find a stable v16.X.Y tag in frappe/erpnext." >&2
    exit 1
  fi
  AXERP_TAG="${UPSTREAM_TAG}-axerp"
  BRANCH="sync/upstream-${UPSTREAM_TAG}"
  echo "✅ Latest stable ERPNext v16 release: $UPSTREAM_TAG"
fi
echo "⬇️  Fetching origin/version-16 and upstream $UPSTREAM_TAG..."
git fetch origin version-16
git fetch upstream "refs/tags/${UPSTREAM_TAG}:refs/tags/${UPSTREAM_TAG}"

# ---- Branch + merge ------------------------------------------------------
echo "🌿 Creating $BRANCH from origin/version-16..."
git switch -c "$BRANCH" origin/version-16

echo "🔄 Merging $UPSTREAM_TAG..."
if git merge --no-ff --no-commit "$UPSTREAM_TAG"; then
  : > "$CONFLICTS_FILE"
  finish
  exit 0
fi

# ---- Conflicts -----------------------------------------------------------
git diff --name-only --diff-filter=U > "$CONFLICTS_FILE"
echo "⚠️  $(wc -l < "$CONFLICTS_FILE") conflicted file(s)."

if [ "$AUTO_RESOLVE" -eq 0 ]; then
  echo "Resolve them by hand, then run: $0 $UPSTREAM_TAG --finish" >&2
  exit 1
fi

BASE_REV="$(git merge-base HEAD "$UPSTREAM_TAG")"
mapfile -t CONFLICTED < "$CONFLICTS_FILE"
set +e
NON_BRAND="$(python3 "$HELPERS" brand-only "$BASE_REV" "${CONFLICTED[@]}")"
brand_rc=$?
set -e
if [ "$brand_rc" -ne 0 ]; then
  echo "❌ These files have fork changes beyond branding. Resolve them by hand:" >&2
  printf '   %s\n' $NON_BRAND >&2
  echo "Then run: $0 $UPSTREAM_TAG --finish" >&2
  exit 1
fi

echo "✅ All conflicts are brand-only on the AXERP side. Taking upstream and re-applying the rebrand."
for path in "${CONFLICTED[@]}"; do
  git checkout --theirs -- "$path"
  git add -- "$path"
done

finish
