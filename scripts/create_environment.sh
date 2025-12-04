#!/bin/bash

set -euo pipefail

ROOT_DIR=$(git rev-parse --show-toplevel)
cd "$ROOT_DIR"

fail() {
  echo "Error: $*" >&2
  exit 1
}

require_clean_worktree() {
  git diff --quiet && git diff --cached --quiet && return
  fail "worktree has uncommitted changes"
}

ensure_tool() {
  command -v "$1" > /dev/null 2>&1 || fail "required tool '$1' not found"
}

latest_environment_number() {
  sed -n 's/.*let latest_environment_number = \([0-9]\+\).*/\1/p' manifest/product_octez.ml | head -n1
}

replace_everywhere() {
  local search=$1
  local replace=$2
  shift 2
  (($# >= 1)) || fail "replace_everywhere: missing target path"
  local -a files=()
  while IFS= read -r -d '' path; do
    files+=("$path")
  done < <(grep -F -rlZ -- "$search" "$@" || true)
  ((${#files[@]})) || return 0
  FROM="$search" TO="$replace" perl -0pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/g' "${files[@]}"
}

format_changed_ocaml_files() {
  local files=()
  while IFS= read -r -d '' path; do
    case "$path" in
    *.ml | *.mli) files+=("$path") ;;
    esac
  done < <(git diff --name-only -z)
  while IFS= read -r -d '' path; do
    case "$path" in
    *.ml | *.mli) files+=("$path") ;;
    esac
  done < <(git ls-files --others --exclude-standard -z)
  if ((${#files[@]})); then
    ocamlformat -i "${files[@]}"
  fi
}

main() {
  for tool in git make dune perl sed grep; do
    ensure_tool "$tool"
  done
  require_clean_worktree

  local latest
  latest=$(latest_environment_number)
  [[ -n "$latest" ]] || fail "cannot determine latest environment"
  local new=$((latest + 1))
  local prev=$((latest - 1))

  echo "Bootstrapping environment V$new from V$latest"

  for ext in ml mli; do
    local src="src/lib_protocol_environment/environment_V${latest}.${ext}"
    local dst="src/lib_protocol_environment/environment_V${new}.${ext}"
    [[ -e "$dst" ]] && fail "$dst already exists"
    cp "$src" "$dst"
    LATEST=$latest NEW=$new perl -0pi -e 's/\bV$ENV{LATEST}\b/V$ENV{NEW}/g' "$dst"
  done

  local sig_src="src/lib_protocol_environment/sigs/v${latest}"
  local sig_dst="src/lib_protocol_environment/sigs/v${new}"
  [[ -d "$sig_dst" ]] && fail "$sig_dst already exists"
  cp -R "$sig_src" "$sig_dst"
  cp "${sig_src}.in.ml" "${sig_dst}.in.ml"
  LATEST=$latest NEW=$new perl -0pi -e 's/\bv$ENV{LATEST}\b/v$ENV{NEW}/g' "${sig_dst}.in.ml"
  local ignore_file="src/lib_protocol_environment/sigs/.ocamlformat-ignore"
  if ! grep -qx "v${new}.ml" "$ignore_file"; then
    echo "v${new}.ml" >> "$ignore_file"
  fi

  LATEST=$latest NEW=$new perl -0pi -e 's/(latest_environment_number = )$ENV{LATEST}/$1$ENV{NEW}/' \
    manifest/product_octez.ml
  make -s -C manifest > /dev/null
  dune build --display=quiet "src/lib_protocol_environment/sigs/v${new}.ml"

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    unless (s/(module V$latest = V\d+\n)/$1 . "module V$new = V$latest\n"/e) {
      my $re = qr/(^module V$latest\b.*?)(?=^module V\d|\z)/ms;
      $_ =~ $re or die "Cannot find module V$latest block in $ARGV\n";
      my $block = $&;
      my $clone = $block =~ s/V$latest/V$new/gr;
      s/$re/$block$clone/;
    }
  ' src/lib_protocol_environment/structs/tezos_protocol_environment_structs.ml

  LATEST=$latest NEW=$new PREV=$prev perl -0pi -e '
    my ($latest,$new,$prev) = @ENV{qw(LATEST NEW PREV)};
    my $count = 0;
    $count += s/(module V$latest = V$prev\n)/$1 . "module V$new = V$latest\n"/e;
    $count += s/(  module V$latest = V$latest\n)/$1 . "  module V$new = V$new\n"/e;
    die "Context anchors missing in $ARGV\n" unless $count == 2;
  ' src/lib_protocol_environment/environment_context_intf.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $anchor = "module V$latest = Environment_V$latest\n";
    s/\Q$anchor\E/$anchor . "module V$new = Environment_V$new\n"/e
      or die "Environment alias anchor missing in $ARGV\n";
  ' src/lib_protocol_environment/tezos_protocol_environment.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $case =
      qr/(^[[:space:]]*\| Some \(V$latest protocol\).*?^[[:space:]]*end : T\))/ms;
    $_ =~ $case or die "registered_protocol build case missing in $ARGV\n";
    my $block = $&;
    my $clone = $block =~ s/V$latest/V$new/gr;
    s/$case/$block$clone/;
  ' src/lib_protocol_updater/registered_protocol.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $re =
      qr/(^module Register_embedded_V$latest\b.*?)(?=^module Register_embedded_|^module VersionTable|\z)/ms;
    $_ =~ $re or die "Register_embedded_V$latest missing in $ARGV\n";
    my $block = $&;
    my $clone = $block =~ s/V$latest/V$new/gr;
    s/$re/$block$clone/;
  ' src/lib_protocol_updater/registered_protocol.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $re =
      qr/(^module Register_embedded_V$latest\b.*?)(?=^module Register_embedded_|^module VersionTable|\z)/ms;
    $_ =~ $re or die "Register_embedded_V$latest missing in $ARGV\n";
    my $block = $&;
    my $clone = $block =~ s/V$latest/V$new/gr;
    s/$re/$block$clone/;
  ' src/lib_protocol_updater/registered_protocol.mli

  for file in \
    src/lib_protocol_compiler/registerer/tezos_protocol_registerer.ml \
    src/lib_protocol_compiler/registerer/tezos_protocol_registerer.mli; do
    LATEST=$latest NEW=$new perl -0pi -e '
      my ($latest,$new) = @ENV{qw(LATEST NEW)};
      my $re =
        qr/(^module type PROTOCOL_V$latest\b.*?-> Env\.Updater\.PROTOCOL\n\n)/ms;
      $_ =~ $re or die "PROTOCOL_V$latest block missing in $ARGV\n";
      my $block = $&;
      my $clone = $block =~ s/V$latest/V$new/gr;
      s/$re/$block$clone/;
    ' "$file"

    LATEST=$latest NEW=$new perl -0pi -e '
      my ($latest,$new) = @ENV{qw(LATEST NEW)};
      my $re =
        qr/(^[[:space:]]*\| V$latest of \(module PROTOCOL_V$latest\)\n)/m;
      $_ =~ $re or next;
      my $match = $&;
      $match =~ /^([[:space:]]*)\|/;
      my $indent = $1 // "";
      my $replacement =
        $match . $indent . "| V$new of (module PROTOCOL_V$new)\n";
      s/$re/$replacement/;
    ' "$file"
  done

  for file in src/lib_base/protocol.mli src/lib_base/protocol.ml; do
    LATEST=$latest NEW=$new perl -0pi -e '
      my ($latest,$new) = @ENV{qw(LATEST NEW)};
      my $re = qr/(^[[:space:]]*\| V$latest\b.*\n)/m;
      $_ =~ $re or die "env_version constructor missing in $ARGV\n";
      my $match = $&;
      $match =~ /^([[:space:]]*)\|/;
      my $indent = $1 // "";
      my $replacement = $match . $indent . "| V$new\n";
      s/$re/$replacement/;
    ' "$file"
  done

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $re = qr/(^[[:space:]]*\| V$latest -> "V$latest"\n)/m;
    $_ =~ $re or die "module_name_of_env_version missing in $ARGV\n";
    my $match = $&;
    $match =~ /^([[:space:]]*)\|/;
    my $indent = $1 // "";
    my $replacement = $match . $indent . "| V$new -> \"V$new\"\n";
    s/$re/$replacement/;
  ' src/lib_base/protocol.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $re = qr/(^[[:space:]]*\| V$latest -> $latest\)\n)/m;
    $_ =~ $re or die "env_version_encoding forward missing in $ARGV\n";
    my $match = $&;
    $match =~ /^([[:space:]]*)\|/;
    my $indent = $1 // "";
    (my $without_close = $match) =~ s/\)\n$/\n/;
    my $replacement = $without_close . $indent . "| V$new -> $new)\n";
    s/$re/$replacement/;
  ' src/lib_base/protocol.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    my $re = qr/(^[[:space:]]*\| $latest -> V$latest\n)/m;
    $_ =~ $re or die "env_version_encoding reverse missing in $ARGV\n";
    my $match = $&;
    $match =~ /^([[:space:]]*)\|/;
    my $indent = $1 // "";
    my $replacement = $match . $indent . "| $new -> V$new\n";
    s/$re/$replacement/;
  ' src/lib_base/protocol.ml

  LATEST=$latest NEW=$new perl -0pi -e '
    my ($latest,$new) = @ENV{qw(LATEST NEW)};
    s/V$latest \)\)/V$latest | V$new ))/g;
    s/V$latest ->/V$latest | V$new ->/g;
  ' src/lib_validation/block_validation.ml

  replace_everywhere "\"expected_env_version\": ${latest}" "\"expected_env_version\": ${new}" \
    src/proto_demo_noops/lib_protocol \
    src/proto_demo_counter/lib_protocol
  local counter_file="src/proto_demo_counter/lib_protocol/TEZOS_PROTOCOL"
  perl -0pi -e '
    s/^([ \t]*)"modules": \[(.*?)\]/format_modules($1, $2)/ems;
    sub format_modules {
      my ($indent, $body) = @_;
      my @items = $body =~ /"([^"]+)"/g;
      my $inner = $indent . "    ";
      my $lines = join "", map { sprintf "%s\"%s\",\n", $inner, $_ } @items;
      $lines =~ s/,\n\z/\n/;
      return sprintf "%s\"modules\": [\n%s%s]", $indent, $lines, $indent;
    }
  ' "$counter_file"
  replace_everywhere "Tezos_protocol_environment.V${latest}.Make" \
    "Tezos_protocol_environment.V${new}.Make" \
    src/proto_demo_noops/lib_protocol \
    src/proto_demo_counter/lib_protocol
  make -s -C manifest > /dev/null

  format_changed_ocaml_files
  git add -A
  git commit -m "Environment/V${new}: bootstrap"

  replace_everywhere "\"expected_env_version\": ${latest}" "\"expected_env_version\": ${new}" \
    src/proto_alpha/lib_protocol \
    src/bin_client/test/proto_test_injection \
    tezt/tests
  replace_everywhere "Tezos_protocol_environment.V${latest}.Make" \
    "Tezos_protocol_environment.V${new}.Make" \
    src/proto_alpha/lib_protocol
  replace_everywhere "Register_embedded_V${latest}" "Register_embedded_V${new}" \
    src/lib_store/unix/test
  make -s -C manifest > /dev/null

  format_changed_ocaml_files
  git add -A
  git commit -m "Proto/Alpha: use env v${new}"

  echo "Environment V${new} created."
}

main "$@"
