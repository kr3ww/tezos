#!/usr/bin/env bash
# gen-nav.sh — emit the mdsite sidebar <nav> as a collapsible tree.
#
# Usage:   gen-nav.sh SRCROOT          (SRCROOT defaults to ".")
# Env:     SRCS_ORDER  top-level reading order (space-separated basenames)
#          EXCLUDE     filenames to skip
#          OUT         build dir name to skip while walking (default _site)
#
# Output: <nav class="site-nav"><ul>...</ul></nav>
#
# Every page <li> carries data-page="<root-relative .html path>" so the
# after-body script can locate the current page. Hrefs are emitted with a
# literal "@ROOT@" prefix; mdsite.mk substitutes the per-depth "../" path.
#
# Each directory becomes <li class="nav-dir"><details>… ; its index.md (if
# present) provides the branch's title and landing link. Files are listed
# before sub-directories. Within the root, SRCS_ORDER wins, then alpha.

set -euo pipefail

ROOT="${1:-.}"
ORDER="${SRCS_ORDER:-}"
EXCLUDE="${EXCLUDE:-}"
OUTDIR="${OUT:-_site}"

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# First H1 of a markdown file, HTML-escaped; falls back to the basename.
title_of() {
  local f="$1" t
  t="$(grep -m1 '^# ' "$f" 2> /dev/null | sed -e 's/^# //')" || true
  [ -z "$t" ] && t="$(basename "${f%.md}")"
  printf '%s' "$t" | esc
}

# Is $1 an includable source file? (skip emacs lock/autosave, empties, EXCLUDE)
valid() {
  local f="$1" b o
  b="$(basename "$f")"
  case "$b" in .\#* | \#*) return 1 ;; esac
  [ -s "$f" ] || return 1
  for o in $EXCLUDE; do [ "$b" = "$o" ] && return 1; done
  return 0
}

# Does the subtree rooted at $1 contain any includable .md file?
has_md() {
  find "$1" -path "$1/$OUTDIR/*" -prune -o \
    -type f -name '*.md' ! -name '.#*' ! -name '#*' ! -empty -print |
    head -1 | grep -q .
}

# landing_of DIR — the .md file (basename) to use as a directory's branch
# entry: index.md by preference, README.md as a fallback. Empty if neither.
landing_of() {
  local dir="$1"
  if [ -f "$dir/index.md" ] && valid "$dir/index.md"; then
    printf 'index.md'
  elif [ -f "$dir/README.md" ] && valid "$dir/README.md"; then
    printf 'README.md'
  fi
}

# emit_files DIR RELBASE [LANDING] — list this dir's .md files. Always
# skips index.md; also skips LANDING (the file promoted to branch entry).
emit_files() {
  local dir="$1" rel="$2" landing="${3-}" f b
  local found=()
  for f in "$dir"/*.md; do
    [ -e "$f" ] || continue
    b="$(basename "$f")"
    [ "$b" = index.md ] && continue
    [ -n "$landing" ] && [ "$b" = "$landing" ] && continue
    valid "$f" || continue
    found+=("$b")
  done
  [ ${#found[@]} -eq 0 ] && return

  local sorted
  mapfile -t sorted < <(printf '%s\n' "${found[@]}" | sort)

  # Root level honors SRCS_ORDER first, then the rest alphabetically.
  if [ -z "$rel" ] && [ -n "$ORDER" ]; then
    local ordered=() rest=() o present
    for o in $ORDER; do
      for b in "${sorted[@]}"; do [ "$b" = "$o" ] && ordered+=("$b"); done
    done
    for b in "${sorted[@]}"; do
      present=0
      for o in $ORDER; do [ "$b" = "$o" ] && present=1; done
      [ "$present" -eq 0 ] && rest+=("$b")
    done
    sorted=("${ordered[@]}" "${rest[@]}")
  fi

  for b in "${sorted[@]}"; do
    local relhtml="${rel}${b%.md}.html"
    printf '<li data-page="%s"><a href="@ROOT@%s">%s</a></li>\n' \
      "$relhtml" "$relhtml" "$(title_of "$dir/$b")"
  done
}

# emit_dirs DIR RELBASE — recurse into sub-directories (alphabetical).
emit_dirs() {
  local dir="$1" rel="$2" sub b subrel landing landing_html
  for sub in "$dir"/*/; do
    [ -d "$sub" ] || continue
    sub="${sub%/}"
    b="$(basename "$sub")"
    case "$b" in "$OUTDIR" | .git) continue ;; esac
    has_md "$sub" || continue
    subrel="${rel}${b}/"
    landing="$(landing_of "$sub")"

    if [ -n "$landing" ]; then
      landing_html="${landing%.md}.html"
      printf '<li class="nav-dir" data-page="%s%s"><details>' "$subrel" "$landing_html"
      printf '<summary><a href="@ROOT@%s%s">%s</a></summary>' \
        "$subrel" "$landing_html" "$(title_of "$sub/$landing")"
    else
      printf '<li class="nav-dir"><details>'
      printf '<summary>%s</summary>' "$(printf '%s' "$b" | esc)"
    fi
    printf '<ul>\n'
    emit_files "$sub" "$subrel" "$landing"
    emit_dirs "$sub" "$subrel"
    printf '</ul></details></li>\n'
  done
}

printf '<nav class="site-nav"><ul>\n'
emit_files "$ROOT" ""
emit_dirs "$ROOT" ""
printf '</ul></nav>\n'
