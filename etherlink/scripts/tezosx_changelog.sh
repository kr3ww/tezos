#!/bin/sh
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Manage the conflict-free changelog fragments of etherlink/CHANGES_TEZOSX.md.
#
# Instead of appending to the 'Unreleased' section of the changelog — which
# every merge request would then edit in the same place, causing rebase
# conflicts and entries stranded above a freshly cut release header — each
# merge request adds one file named after its merge request number in
# etherlink/.changes/tezosx/<section>/. Those fragments are assembled into
# CHANGES_TEZOSX.md once, when a release is cut.
#
# See etherlink/.changes/tezosx/README.md.

set -eu

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ETHERLINK_DIR=$(dirname "$SCRIPT_DIR")
CHANGES_DIR="$ETHERLINK_DIR/.changes/tezosx"
CHANGELOG="$ETHERLINK_DIR/CHANGES_TEZOSX.md"

# Same two paths, relative to the repository root: 'git show' and 'git ls-tree'
# address a branch's content, not the working tree.
CHANGES_PATH="etherlink/.changes/tezosx"
CHANGELOG_PATH="etherlink/CHANGES_TEZOSX.md"

# Directory in which a merge request that needs no changelog entry says so, by
# adding an empty file named after its number.
NO_CHANGELOG_DIR="no_changelog"

# Sections of CHANGES_TEZOSX.md, as '<directory>|<heading>', in the order in
# which they appear in the changelog. This table is the single source of truth
# for the set of valid section directories.
sections() {
  cat << 'EOF'
evm_runtime|EVM Runtime
michelson_runtime|Michelson Runtime
nac|Native Atomic Composability
storage_versions|Storage versions
internals|Internals
EOF
}

# The body of the 'Unreleased' section, regenerated as-is by 'release'.
unreleased_block() {
  cat << 'EOF'
## Unreleased

Entries for the next release live as one file per merge request under
[`.changes/tezosx/`](.changes/tezosx/), to avoid rebase conflicts and entries
stranded above a freshly cut release header. See
[`.changes/tezosx/README.md`](.changes/tezosx/README.md).
EOF
}

error() {
  printf 'Error: %s\n' "$1" >&2
}

die() {
  error "$1"
  exit 1
}

usage() {
  cat << EOF
Usage: $0 <command> [<argument>...]

Commands:
  check [<mr-number>]        Check that the merge request declares a changelog
                             entry, or declares that it needs none. Defaults to
                             \$CI_MERGE_REQUEST_IID; only checks the repository
                             invariants if that variable is unset.
  preview [<option>...]      Print the changelog section that 'release' would
                             generate from the fragments currently present.
  release [<option>...] <version> <hash>
                             Insert the assembled section as
                             '## Version <version> (<hash>)' in
                             etherlink/CHANGES_TEZOSX.md and delete the
                             consumed fragments.

Options of 'preview' and 'release', which must come before the arguments:
  --released-in <branch>     Leave out the entries that <branch> already
                             documents — either in its own changelog or as its
                             own fragments — and delete their fragments without
                             adding them to the assembled section. Typically a
                             production branch such as 'tezosx-athena'. Can be
                             repeated.
EOF
}

# List the section directories.
section_dirs() {
  sections | cut -d'|' -f1
}

# List the directories in which a merge request can declare itself: one per
# changelog section, plus the one saying that no entry is needed.
declaration_dirs() {
  section_dirs
  printf '%s\n' "$NO_CHANGELOG_DIR"
}

# Report the layout problems of a single file of the fragment directory, if any.
# Kept in its own function because bash 3.2 (the /bin/sh of macOS) mis-parses a
# 'case' statement nested in a command substitution.
validate_file() {
  rel=${1#"$CHANGES_DIR"/}
  case "$rel" in
  README.md) return 0 ;;
  */*) ;;
  *)
    printf 'unexpected file %s\n' "$rel"
    return 0
    ;;
  esac
  dir=${rel%%/*}
  base=${rel#*/}
  if ! declaration_dirs | grep -qx -- "$dir"; then
    printf 'unknown section directory in %s\n' "$rel"
    return 0
  fi
  case "$base" in
  .gitkeep) return 0 ;;
  *.md) ;;
  *)
    printf 'fragment %s is not a markdown file\n' "$rel"
    return 0
    ;;
  esac
  case "${base%.md}" in
  '' | *[!0-9]*)
    printf 'fragment %s is not named <mr-number>.md\n' "$rel"
    return 0
    ;;
  esac
  if [ "$dir" = "$NO_CHANGELOG_DIR" ]; then
    if [ -s "$1" ]; then
      printf '%s must be empty: it only says that this merge request needs no changelog entry\n' "$rel"
    fi
    return 0
  fi
  if [ ! -s "$1" ]; then
    printf 'fragment %s is empty\n' "$rel"
  elif ! head -1 "$1" | grep -q '^- '; then
    printf 'fragment %s does not start with a markdown bullet ("- ")\n' "$rel"
  elif grep -q "(!${base%.md})" "$1"; then
    printf 'fragment %s spells out its own merge request reference, which is appended automatically\n' "$rel"
  fi
}

# Report the merge requests that both provide an entry and declare that they
# need none.
validate_no_contradiction() {
  for marker in "$CHANGES_DIR/$NO_CHANGELOG_DIR"/*.md; do
    [ -e "$marker" ] || continue
    mr=$(basename "$marker" .md)
    section_dirs | while read -r dir; do
      if [ -f "$CHANGES_DIR/$dir/$mr.md" ]; then
        printf '%s/%s.md says that no entry is needed, but %s/%s.md provides one\n' \
          "$NO_CHANGELOG_DIR" "$mr" "$dir" "$mr"
      fi
    done
  done
}

# Check that the fragment directory contains nothing but the README, the
# .gitkeep placeholders and files named '<mr-number>.md' in a known directory. A
# fragment in a misspelled section directory would otherwise be silently ignored
# when the release is assembled.
validate_layout() {
  errors=$(
    find "$CHANGES_DIR" -type f | sort | while read -r file; do
      validate_file "$file"
    done
    validate_no_contradiction
  )
  if [ -n "$errors" ]; then
    printf '%s\n' "$errors" | while read -r line; do error "$line"; done
    printf 'Valid directories are:\n' >&2
    declaration_dirs | sed 's|^|  .changes/tezosx/|' >&2
    return 1
  fi
}

# Check that nobody wrote an entry in the changelog itself: the 'Unreleased'
# section is written by 'release' only, and holds nothing but a pointer to the
# fragment directory.
check_unreleased_empty() {
  stranded=$(
    awk '
      /^## Unreleased/ { inside = 1; next }
      /^## / { inside = 0 }
      inside && /^(- |### )/ { print }
    ' "$CHANGELOG"
  )
  if [ -n "$stranded" ]; then
    error "the 'Unreleased' section of ${CHANGELOG#"$ETHERLINK_DIR"/} is not empty."
    cat >&2 << EOF
The Tezos X changelog is written by '$0 release' only. An entry belongs in a
fragment under .changes/tezosx/, not in the changelog itself — that is what
keeps it conflict-free. Move these lines to a fragment:

$stranded
EOF
    return 1
  fi
}

# List the '<mr-number>.md' files of a directory, most recent merge request
# first.
list_fragments() {
  dir="$CHANGES_DIR/$1"
  [ -d "$dir" ] || return 0
  {
    find "$dir" -maxdepth 1 -type f -name '*.md' |
      sed 's|.*/||; s|\.md$||' |
      grep -x '[0-9][0-9]*' |
      sort -rn |
      sed "s|^|$dir/|; s|\$|.md|"
  } || true
}

# Print the contents of a fragment, appending its merge request reference at the
# end of every bullet that does not already carry one.
print_fragment() {
  awk -v mr="$(basename "$1" .md)" '
    { lines[NR] = $0 }
    END {
      last = 0
      for (i = 1; i <= NR; i++) if (lines[i] ~ /[^ \t]/) last = i
      if (last == 0) exit 0
      for (i = 1; i <= last; i++) {
        if (lines[i] !~ /[^ \t]/) continue
        # A bullet ends on the last non-blank line of the fragment, and on the
        # line before the one that opens the next bullet.
        ends = (i == last)
        if (!ends) {
          for (j = i + 1; j <= last && lines[j] !~ /[^ \t]/; j++) continue
          ends = (lines[j] ~ /^- /)
        }
        if (ends && lines[i] !~ /\(![0-9]+\)[ \t]*$/) lines[i] = lines[i] " (!" mr ")"
      }
      for (i = 1; i <= last; i++) print lines[i]
    }
  ' "$1"
}

# Merge request numbers whose entry another branch already documents, as
# '<mr-number> <branch>' lines. Filled by --released-in.
RELEASED_ELSEWHERE=""

# Resolve a branch name to a ref that exists locally, preferring the local
# branch over its remote-tracking counterpart.
resolve_branch() {
  for ref in "$1" "origin/$1"; do
    if git rev-parse --verify --quiet "$ref^{commit}" > /dev/null 2>&1; then
      printf '%s\n' "$ref"
      return 0
    fi
  done
  return 1
}

# Print the merge request numbers that a ref already documents: those referenced
# by its changelog, and those it declares as its own fragments. Changelog
# references come in several shapes — '(!123)', '(!123 !124)', '(!123, !124)' —
# so every '!<number>' token is collected, whatever separates them.
mrs_documented_in() {
  {
    git show "$1:$CHANGELOG_PATH" 2> /dev/null |
      grep -o '![0-9][0-9]*' |
      tr -d '!'
    git ls-tree -r --name-only "$1" -- "$CHANGES_PATH" 2> /dev/null |
      sed -n 's|.*/\([0-9][0-9]*\)\.md$|\1|p'
  } | sort -un || true
}

# Print the branch that already documents a merge request, if any.
released_elsewhere() {
  printf '%s\n' "$RELEASED_ELSEWHERE" | sed -n "s|^$1 ||p" | head -1
}

# Print the fragments of a section that this release must document, i.e. all of
# them but the ones another branch already documents.
fragments_to_release() {
  list_fragments "$1" | while read -r fragment; do
    if [ -z "$(released_elsewhere "$(basename "$fragment" .md)")" ]; then
      printf '%s\n' "$fragment"
    fi
  done
}

# Print the fragments left out of the release, and where they are documented.
skipped_fragments() {
  section_dirs | while read -r dir; do
    list_fragments "$dir" | while read -r fragment; do
      branch=$(released_elsewhere "$(basename "$fragment" .md)")
      if [ -n "$branch" ]; then
        printf '  %s (already documented in %s)\n' \
          "${fragment#"$ETHERLINK_DIR"/}" "$branch"
      fi
    done
  done
}

# Print the sections assembled from the fragments to release. Sections without
# any fragment are omitted.
assemble() {
  sections | while IFS='|' read -r dir heading; do
    fragments=$(fragments_to_release "$dir")
    if [ -n "$fragments" ]; then
      printf '### %s\n\n' "$heading"
      printf '%s\n' "$fragments" | while read -r fragment; do
        print_fragment "$fragment"
      done
      printf '\n'
    fi
  done
}

# Print how a merge request declares itself, one path per line.
declarations_of() {
  declaration_dirs | while read -r dir; do
    if [ -f "$CHANGES_DIR/$dir/$1.md" ]; then
      printf '  .changes/tezosx/%s/%s.md\n' "$dir" "$1"
    fi
  done
}

# Explain how to declare the changelog entry of a merge request.
declaration_help() {
  cat << EOF
Add the entry of this merge request to the Tezos X changelog by creating

  etherlink/.changes/tezosx/<section>/$1.md

where <section> is one of:

$(section_dirs | sed 's|^|  |')

The file holds the markdown bullet(s) to insert under that section, for
instance:

  - The kernel no longer accepts blueprints signed by a rotated sequencer key.

Do not write the '(!$1)' reference: it is appended when the release is
assembled. See etherlink/.changes/tezosx/README.md.

If this merge request needs no changelog entry, say so with an empty file:

  touch etherlink/.changes/tezosx/$NO_CHANGELOG_DIR/$1.md
EOF
}

cmd_check() {
  validate_layout
  check_unreleased_empty
  mr=${1:-${CI_MERGE_REQUEST_IID:-}}
  if [ -z "$mr" ]; then
    printf 'No merge request number given: only checked the changelog invariants.\n'
    return 0
  fi
  found=$(declarations_of "$mr")
  if [ -n "$found" ]; then
    printf 'Merge request !%s declares its Tezos X changelog entry:\n%s\n' "$mr" "$found"
    return 0
  fi
  error "merge request !$mr declares no Tezos X changelog entry."
  printf '\n%s\n' "$(declaration_help "$mr")" >&2
  return 1
}

# Print the '<mr-number> <branch>' pairs requested by the --released-in options
# at the head of the argument list, and fail if a branch cannot be used. The
# caller assigns the result to [RELEASED_ELSEWHERE]: this cannot set the variable
# itself, since a command substitution runs in a subshell.
collect_released_in() {
  while [ $# -gt 0 ]; do
    case "$1" in
    --released-in)
      if [ $# -lt 2 ]; then
        error "--released-in requires a branch name."
        return 1
      fi
      branch=$2
      shift 2
      ;;
    --released-in=*)
      branch=${1#--released-in=}
      shift
      ;;
    --) break ;;
    -*)
      error "unknown option '$1'."
      return 1
      ;;
    *) break ;;
    esac
    if [ -z "$branch" ]; then
      error "--released-in requires a branch name."
      return 1
    fi
    ref=$(resolve_branch "$branch") || {
      error "branch '$branch' is unknown here."
      printf 'Fetch it first: git fetch origin %s\n' "$branch" >&2
      return 1
    }
    documented=$(mrs_documented_in "$ref")
    if [ -z "$documented" ]; then
      error "'$branch' documents no merge request — is it the right branch?"
      return 1
    fi
    printf '%s\n' "$documented" | sed "s|\$| $branch|"
  done
}

# Print how many leading arguments are options of 'preview' and 'release', so
# that the caller can shift them away. Assumes they were validated by
# [collect_released_in].
count_release_options() {
  count=0
  while [ $# -gt 0 ]; do
    case "$1" in
    --released-in)
      [ $# -ge 2 ] || break
      count=$((count + 2))
      shift 2
      ;;
    --released-in=*)
      count=$((count + 1))
      shift
      ;;
    --)
      count=$((count + 1))
      break
      ;;
    *) break ;;
    esac
  done
  printf '%s\n' "$count"
}

cmd_preview() {
  RELEASED_ELSEWHERE=$(collect_released_in "$@")
  shift "$(count_release_options "$@")"
  if [ $# -ne 0 ]; then
    usage >&2
    exit 1
  fi
  validate_layout
  body=$(assemble)
  skipped=$(skipped_fragments)
  if [ -n "$skipped" ]; then
    printf 'Left out of the release:\n%s\n\n' "$skipped"
  fi
  if [ -z "$body" ]; then
    printf 'Nothing to release from %s.\n' "${CHANGES_DIR#"$ETHERLINK_DIR"/}"
    return 0
  fi
  printf '%s\n' "$body"
}

cmd_release() {
  RELEASED_ELSEWHERE=$(collect_released_in "$@")
  shift "$(count_release_options "$@")"
  if [ $# -ne 2 ]; then
    usage >&2
    exit 1
  fi
  version=$1
  hash=$2
  case "$version" in
  '' | *[!0-9.]*) die "'$version' is not a valid version number (expected e.g. 0.8)." ;;
  esac
  case "$hash" in
  '' | *[!0-9a-f]*) die "'$hash' is not a valid kernel commit hash." ;;
  esac
  validate_layout
  # 'Unreleased' is rewritten below, so an entry left there would be lost.
  check_unreleased_empty
  body=$(assemble)
  skipped=$(skipped_fragments)
  if [ -z "$body" ]; then
    if [ -z "$skipped" ]; then
      die "no changelog fragment in ${CHANGES_DIR#"$ETHERLINK_DIR"/}: nothing to release."
    fi
    error "every entry is already documented elsewhere:"
    printf '%s\n' "$skipped" >&2
    cat >&2 << EOF

Version $version would document nothing. Cut it without --released-in if those
entries do belong to this changelog after all, or delete the fragments by hand
if they do not.
EOF
    exit 1
  fi
  tmp=$(mktemp)
  {
    awk '/^## Unreleased/ { exit } { print }' "$CHANGELOG"
    unreleased_block
    printf '\n## Version %s (%s)\n\n%s\n\n' "$version" "$hash" "$body"
    awk 'found || /^## Version / { found = 1; print }' "$CHANGELOG"
  } > "$tmp"
  mv "$tmp" "$CHANGELOG"
  count=0
  for dir in $(declaration_dirs); do
    for fragment in $(list_fragments "$dir"); do
      rm -f "$fragment"
      count=$((count + 1))
    done
  done
  printf 'Updated %s with version %s (%s).\n' \
    "${CHANGELOG#"$ETHERLINK_DIR"/}" "$version" "$hash"
  if [ -n "$skipped" ]; then
    printf 'Deleted without documenting them here:\n%s\n' "$skipped"
  fi
  printf 'Removed %s changelog declaration(s). Review the result with:\n' "$count"
  printf '  git add -A etherlink && git diff --cached etherlink\n'
}

if [ $# -lt 1 ]; then
  usage >&2
  exit 1
fi
command=$1
shift
case "$command" in
check) cmd_check "$@" ;;
preview) cmd_preview "$@" ;;
release) cmd_release "$@" ;;
-h | --help | help) usage ;;
*)
  usage >&2
  exit 1
  ;;
esac
