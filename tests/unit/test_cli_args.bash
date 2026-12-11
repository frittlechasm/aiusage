#!/usr/bin/env bash
# Unit tests: provider_is_known, provider_label, and CLI argument parsing (subprocess).
# shellcheck source=../helpers/common.bash
source "$(dirname "$0")/../helpers/common.bash"

tmp_root=$(mktemp -d)
trap 'rm -rf "$tmp_root"; _test_summary' EXIT

deps_bin="$tmp_root/deps-bin"
mkdir -p "$deps_bin"
printf '#!/usr/bin/env sh\nexit 0\n' >"$deps_bin/jq"
printf '#!/usr/bin/env sh\nexit 0\n' >"$deps_bin/curl"
chmod 755 "$deps_bin/jq" "$deps_bin/curl"
test_path="$deps_bin:/usr/bin:/bin"

# PATH without curl or jq. Plain /bin is not enough: usrmerge distros link it to /usr/bin.
no_deps_path="$tmp_root/no-deps-path"
mkdir -p "$no_deps_path"
ln -s "$(command -v cat)" "$no_deps_path/cat"
ln -s "$(command -v uname)" "$no_deps_path/uname"

# ── provider_is_known / provider_label ────────────────────

assert_exit_1 "provider_is_known: CLAUDE uppercase" provider_is_known "CLAUDE"
assert_eq "Grok Build" "$(provider_label 'cursor')" "provider_label: cursor"
assert_eq "Grok Build TUI" "$(provider_label 'grok')" "provider_label: grok"

# ── CLI: help and entry point (subprocess) ────────────────

out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" --help 2>&1); code=$?
assert_eq "0" "$code"           "--help: exits 0"
assert_contains "$out" "Usage:" "--help: shows usage header"

# An exported test-only environment variable must not disable normal CLI execution.
out=$(env PATH="$test_path" AIUSAGE_SOURCED=1 bash "$AIUSAGE_SCRIPT" --help 2>&1); code=$?
assert_eq "0" "$code"           "AIUSAGE_SOURCED env: --help still exits 0"
assert_contains "$out" "Usage:" "AIUSAGE_SOURCED env: --help still shows usage header"

# ── CLI: missing dependencies (subprocess) ────────────────

out=$(env PATH="$no_deps_path" /bin/bash "$AIUSAGE_SCRIPT" claude 2>&1); code=$?
assert_eq "1" "$code" "missing deps: exits 1"
assert_contains "$out" "missing required dependencies" "missing deps: reports dependency error"
# Strict mode must stay active inside run_from_args: a failed dependency
# check aborts instead of falling through to provider detection.
assert_not_contains "$out" "claude is not installed" "missing deps: errexit stops before provider handling"

# ── CLI: unknown provider (subprocess) ────────────────────

err=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" notaprovider 2>&1 >/dev/null); code=$?
assert_eq "1" "$code"                             "unknown provider: exits 1"
assert_contains "$err" "Unknown provider"         "unknown provider: error message"

# Error paths still end with the trailing newline the success path prints.
out_file="$tmp_root/out.txt"
env PATH="$test_path" bash "$AIUSAGE_SCRIPT" notaprovider >"$out_file" 2>&1 || true
assert_eq "1" "$(tail -c 1 "$out_file" | wc -l | tr -d ' ')" "unknown provider: output ends with newline"

# ── CLI: provider ordering and deduplication ──────────────

run_named_providers() { printf '%s' "$*"; }
out=$(run_from_args claude codex codex)
assert_eq "claude codex" "$out" "Codex selection: preserves order and deduplicates"
