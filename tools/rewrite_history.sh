#!/usr/bin/env bash
# Rewrite the repository's history to remove the old GitHub handle.
#
# What it does, in a NEW directory (your working clone is never touched):
#   1. Clones the GitHub repository fresh.
#   2. Records the old commit of each tag and the blob hash of each frozen plan file.
#   3. Runs git filter-repo to replace the old handle in author/committer/tagger
#      names, commit and tag messages, and file contents, everywhere in history.
#   4. Checks that no instance is left (metadata, messages, tags, every blob, ref names).
#   5. Writes docs/history_rewrite.md (old -> new hash for every commit and tag, and
#      proof that the frozen plan files are byte-identical), updates the cited
#      tag hashes in the paper, and commits that record on top of master.
#   6. Prints a summary. It never pushes.
#
# Requirements: git >= 2.36, git-filter-repo (Debian: sudo apt install git-filter-repo).
# Usage: OLD_HANDLE=<old handle> tools/rewrite_history.sh <new-directory> [source-url]
#
# The old handle is passed in at run time, so this file contains it in no form.

set -euo pipefail

OLD="${OLD_HANDLE:?set OLD_HANDLE to the old handle, e.g. OLD_HANDLE=... tools/rewrite_history.sh <dir>}"
NEW="dpfle"
NEW_NAME="David Fleischer"   # name already used on the other commits by David
FROZEN_FILES=(docs/analysis_plan.md studies/retention/analysis_plan.md)

WORK="${1:?usage: OLD_HANDLE=<old handle> tools/rewrite_history.sh <new-directory> [source-url]}"
SRC="${2:-https://github.com/dpfle/lichess-fairplay.git}"
SELF="$(readlink -f "$0")"

if [ -e "$WORK" ]; then
  echo "error: $WORK already exists; pass a new directory" >&2
  exit 1
fi
command -v git-filter-repo >/dev/null || { echo "error: git-filter-repo not installed (sudo apt install git-filter-repo)" >&2; exit 1; }

count_hits() {
  # Prints the number of places the old handle still appears in the repo at $1.
  local d="$1" n=0 k
  k=$(git -C "$d" log --all --format='%an%n%ae%n%cn%n%ce%n%B' | grep -ci "$OLD" || true); n=$((n + k))
  k=$(git -C "$d" for-each-ref refs/tags --format='%(taggername)%n%(taggeremail)%n%(contents)' | grep -ci "$OLD" || true); n=$((n + k))
  k=$(git -C "$d" for-each-ref --format='%(refname)' | grep -ci "$OLD" || true); n=$((n + k))
  k=$(git -C "$d" rev-list --all --objects | cut -d' ' -f1 \
      | git -C "$d" cat-file --batch-check='%(objecttype) %(objectname)' \
      | awk '$1=="blob"{print $2}' \
      | git -C "$d" cat-file --batch | grep -aci "$OLD" || true); n=$((n + k))
  echo "$n"
}

echo "== 1. Fresh clone of $SRC into $WORK"
git clone --quiet --no-local "$SRC" "$WORK"
cd "$WORK"
git fetch --quiet --tags origin
others=$(git for-each-ref refs/remotes/origin --format='%(refname:lstrip=3)' | grep -vxE 'HEAD|master' || true)
if [ -n "$others" ]; then
  echo "note: these remote branches will NOT be carried over (only master and tags are):"
  echo "$others" | sed 's/^/  - /'
fi
# Keep only master and tags so nothing else is rewritten or carried along.
git checkout --quiet -B master origin/master
git for-each-ref refs/heads refs/remotes --format='%(refname)' | while read -r r; do
  [ "$r" = refs/heads/master ] || git update-ref -d "$r"
done
git remote remove origin

echo "   instances before: $(count_hits .)"

echo "== 2. Record the state before the rewrite"
TAGS=$(git tag --list | sort)
declare -A OLD_TAG OLD_BLOB
for t in $TAGS; do
  OLD_TAG[$t]=$(git rev-parse "$t^{commit}")
  for f in "${FROZEN_FILES[@]}"; do
    OLD_BLOB[$t:$f]=$(git rev-parse --verify --quiet "$t^{commit}:$f" || echo "-")
  done
done
OLD_MASTER=$(git rev-parse master)

echo "== 3. git filter-repo"
FR_VERSION=$(git filter-repo --version)
OLD_PY_BYTES="b'$OLD'"
git filter-repo --force \
  --name-callback "
import re
return b'$NEW_NAME' if name.lower() == $OLD_PY_BYTES else re.sub(rb'(?i)$OLD', b'$NEW', name)
" \
  --email-callback "
import re
return re.sub(rb'(?i)$OLD', b'$NEW', email)
" \
  --message-callback "
import re
return re.sub(rb'(?i)$OLD', b'$NEW', message)
" \
  --blob-callback "
import re
blob.data = re.sub(rb'(?i)$OLD', b'$NEW', blob.data)
"

echo "== 4. Check"
LEFT=$(count_hits .)
echo "   instances after: $LEFT"
[ "$LEFT" -eq 0 ] || { echo "error: instances remain; nothing was committed" >&2; exit 1; }

NEW_MASTER=$(git rev-parse master)
declare -A NEW_TAG NEW_BLOB
for t in $TAGS; do
  NEW_TAG[$t]=$(git rev-parse "$t^{commit}")
  for f in "${FROZEN_FILES[@]}"; do
    NEW_BLOB[$t:$f]=$(git rev-parse --verify --quiet "$t^{commit}:$f" || echo "-")
    if [ "${OLD_BLOB[$t:$f]}" != "${NEW_BLOB[$t:$f]}" ]; then
      echo "error: $f at $t changed content in the rewrite" >&2; exit 1
    fi
  done
done

echo "== 5. Write the record"
MAP=.git/filter-repo/commit-map
DOC=docs/history_rewrite.md
TODAY=$(date -u +%Y-%m-%d)
git checkout --quiet master
{
  cat <<EOF
# History rewrite record

On $TODAY the repository's git history was rewritten to replace David's former
GitHub handle with the current one (\`$NEW\`), in commit author and committer names,
tag authors, commit messages and file contents. The rewrite used
[\`tools/rewrite_history.sh\`](../tools/rewrite_history.sh) and git filter-repo
\`$FR_VERSION\`. Nothing else changed: dates, emails (apart from the handle),
messages and file contents are as before.

Every commit hash changed, because a commit's hash covers its parents. This file
maps each old hash to its new one, so that hashes cited before $TODAY (for example
the pre-registration commit \`a9a08ad\` in \`docs/analysis_plan.md\`) can still be
checked.

## Tags and the frozen analysis plans

Git hashes a file by its content alone, so an unchanged file keeps its blob hash
through any rewrite. The plan files below have the same blob hash before and after,
which shows that the pre-registered text is byte-for-byte what was tagged.

| Tag | Old commit | New commit |
|---|---|---|
EOF
  for t in $TAGS; do
    echo "| \`$t\` | \`${OLD_TAG[$t]}\` | \`${NEW_TAG[$t]}\` |"
  done
  echo
  echo "| Tag | File | Blob hash (before = after) |"
  echo "|---|---|---|"
  for t in $TAGS; do
    for f in "${FROZEN_FILES[@]}"; do
      [ "${NEW_BLOB[$t:$f]}" = "-" ] || echo "| \`$t\` | \`$f\` | \`${NEW_BLOB[$t:$f]}\` |"
    done
  done
  cat <<EOF

To check a row: \`git rev-parse <new commit>:<file>\` prints the blob hash, and
\`git hash-object <file>\` on a copy of the plan from anywhere else (for example an
old clone) prints the same hash if the content is identical.

## Every commit on master, old to new

Oldest first. The old tip of master was \`$OLD_MASTER\`.

| Date (UTC) | Old commit | New commit | Subject |
|---|---|---|---|
EOF
  TZ=UTC git log --reverse --format='%H%x09%ad%x09%s' --date=format-local:%Y-%m-%d master \
  | while IFS=$'\t' read -r new date subj; do
      old=$(awk -v n="$new" '$2==n{print $1}' "$MAP")
      subj=${subj//|/\\|}
      echo "| $date | \`${old:-?}\` | \`$new\` | $subj |"
    done
} > "$DOC"

# Copy this script into the repo so the record says exactly how it was made.
mkdir -p tools
cp "$SELF" tools/rewrite_history.sh
chmod +x tools/rewrite_history.sh

# Update short tag hashes cited elsewhere (the paper cites both pre-registration
# commits). The frozen plan files are excluded: they stay byte-identical.
for t in $TAGS; do
  o=${OLD_TAG[$t]:0:7}; n=${NEW_TAG[$t]:0:7}
  git grep -lI "$o" -- . ':!docs/history_rewrite.md' ':!tools/rewrite_history.sh' \
    $(printf ":!%s " "${FROZEN_FILES[@]}") | while read -r f; do
      sed -i "s/$o/$n/g" "$f"
      echo "   updated $o -> $n in $f"
    done
done

git add -A
git commit --quiet -m "Record history rewrite: old-to-new hash map, new tag hashes in the paper

The history was rewritten with tools/rewrite_history.sh to replace the former
GitHub handle. docs/history_rewrite.md maps every old commit hash to its new one
and shows that the frozen plan files are byte-identical."

LEFT=$(count_hits .)
echo "   instances after the record commit: $LEFT"
[ "$LEFT" -eq 0 ] || { echo "error: the record commit introduced an instance" >&2; exit 1; }

echo
echo "== Done. Nothing was pushed."
for t in $TAGS; do echo "   $t: ${OLD_TAG[$t]:0:7} -> ${NEW_TAG[$t]:0:7}"; done
echo "   master: $(git rev-parse --short master) ($(git rev-list --count master) commits)"
echo "   record: $WORK/$DOC"
