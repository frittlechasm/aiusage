#!/usr/bin/env bash
# Unit tests: provider_is_known, provider_label, provider_list_contains,
# provider_unavailable_message, and CLI argument parsing (subprocess).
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

# ── provider_is_known ─────────────────────────────────────

assert_exit_0 "provider_is_known: claude"    provider_is_known "claude"
assert_exit_0 "provider_is_known: codex"     provider_is_known "codex"
assert_exit_0 "provider_is_known: cursor"    provider_is_known "cursor"
assert_exit_0 "provider_is_known: gemini"    provider_is_known "gemini"
assert_exit_0 "provider_is_known: jetbrains" provider_is_known "jetbrains"
assert_exit_0 "provider_is_known: copilot"   provider_is_known "copilot"
assert_exit_0 "provider_is_known: opencode-go" provider_is_known "opencode-go"
assert_exit_1 "provider_is_known: openai"    provider_is_known "openai"
assert_exit_1 "provider_is_known: foobar"    provider_is_known "foobar"
assert_exit_1 "provider_is_known: empty"     provider_is_known ""
assert_exit_1 "provider_is_known: CLAUDE uppercase" provider_is_known "CLAUDE"

# ── provider_label ────────────────────────────────────────

assert_eq "Claude"    "$(provider_label 'claude')"    "provider_label: claude"
assert_eq "Codex"     "$(provider_label 'codex')"     "provider_label: codex"
assert_eq "Grok Build" "$(provider_label 'cursor')" "provider_label: cursor"
assert_eq "Gemini"    "$(provider_label 'gemini')"    "provider_label: gemini"
assert_eq "JetBrains" "$(provider_label 'jetbrains')" "provider_label: jetbrains"
assert_eq "Copilot"   "$(provider_label 'copilot')"   "provider_label: copilot"
assert_eq "OpenCode Go" "$(provider_label 'opencode-go')" "provider_label: opencode-go"
assert_eq "Grok Build TUI" "$(provider_label 'grok')" "provider_label: grok"

# ── provider_list_contains ────────────────────────────────

assert_exit_0 "list_contains: item in middle"  provider_list_contains "foo" "bar" "foo" "baz"
assert_exit_0 "list_contains: single match"    provider_list_contains "x" "x"
assert_exit_1 "list_contains: item absent"     provider_list_contains "foo" "bar" "baz"
assert_exit_1 "list_contains: empty list"      provider_list_contains "foo"

# ── provider_unavailable_message ──────────────────────────

out=$(provider_unavailable_message "claude")
assert_contains "$out" "claude"     "unavailable_message: claude mentions provider"

out=$(provider_unavailable_message "cursor")
assert_contains "$out" "CURSOR_COOKIE" "unavailable_message: cursor mentions env var"

out=$(provider_unavailable_message "copilot")
assert_contains "$out" "COPILOT_GITHUB_TOKEN" "unavailable_message: copilot mentions env var"

out=$(provider_unavailable_message "opencode-go")
assert_contains "$out" "OPENCODE_GO_API_KEY" "unavailable_message: opencode-go mentions env var"


# ── CLI: help flags (subprocess) ──────────────────────────

out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" --help 2>&1); code=$?
assert_eq "0" "$code"           "--help: exits 0"
assert_contains "$out" "Usage:" "--help: shows usage header"
assert_contains "$out" "claude" "--help: lists providers"
assert_contains "$out" "cursor       Show Grok Build usage (browser session or CURSOR_COOKIE)" "--help: documents the cursor command"
assert_contains "$out" "grok         Show Grok Build TUI usage (uses grok login)" "--help: documents the grok command"
assert_contains "$out" "antigravity" "--help: documents Antigravity"
assert_contains "$out" "Gemini Code Assist usage (deprecated, explicit only)" "--help: marks Gemini deprecated"
assert_contains "$out" "aiusage update" "--help: documents self-update command"

out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" -h 2>&1); code=$?
assert_eq "0" "$code"           "-h: exits 0"
assert_contains "$out" "Usage:" "-h: shows usage header"

out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" help 2>&1); code=$?
assert_eq "0" "$code"           "help: exits 0"
assert_contains "$out" "Usage:" "help: shows usage header"

# ── CLI: version flag (subprocess) ───────────────────────

out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" --version 2>&1); code=$?
assert_eq "0" "$code" "--version: exits 0"
assert_eq "aiusage 0.3.0" "$out" "--version: prints release version"

# An exported test-only environment variable must not disable normal CLI execution.
out=$(env PATH="$test_path" AIUSAGE_SOURCED=1 bash "$AIUSAGE_SCRIPT" --help 2>&1); code=$?
assert_eq "0" "$code"           "AIUSAGE_SOURCED env: --help still exits 0"
assert_contains "$out" "Usage:" "AIUSAGE_SOURCED env: --help still shows usage header"

# ── CLI: missing dependencies (subprocess) ────────────────

out=$(env PATH="$no_deps_path" /bin/bash "$AIUSAGE_SCRIPT" claude 2>&1); code=$?
assert_eq "1" "$code" "missing deps: exits 1"
assert_contains "$out" "missing required dependencies" "missing deps: reports dependency error"
assert_contains "$out" "Install missing dependencies" "missing deps: prints install hint"
# Strict mode must stay active inside run_from_args: a failed dependency
# check aborts instead of falling through to provider detection.
assert_not_contains "$out" "claude is not installed" "missing deps: errexit stops before provider handling"

# ── CLI: unknown provider (subprocess) ────────────────────

env PATH="$test_path" bash "$AIUSAGE_SCRIPT" notaprovider >/dev/null 2>&1; code=$?
assert_eq "1" "$code"                             "unknown provider: exits 1"

err=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" notaprovider 2>&1 >/dev/null) || true
assert_contains     "$err" "Unknown provider"     "unknown provider: error message"
assert_contains     "$err" "notaprovider"         "unknown provider: names the bad provider"
assert_contains     "$err" "Usage:"               "unknown provider: shows usage hint"

# Error paths still end with the trailing newline the success path prints.
out_file="$tmp_root/out.txt"
env PATH="$test_path" bash "$AIUSAGE_SCRIPT" notaprovider >"$out_file" 2>&1 || true
assert_eq "1" "$(tail -c 1 "$out_file" | wc -l | tr -d ' ')" "unknown provider: output ends with newline"

env PATH="$test_path" bash "$AIUSAGE_SCRIPT" --help >"$out_file" 2>&1
assert_eq "1" "$(tail -c 1 "$out_file" | wc -l | tr -d ' ')" "--help: output ends with newline"

# ── CLI: known providers parse without hitting provider backends ──

run_named_providers() { return 0; }
run_all_parallel() { return 0; }

for p in claude codex cursor gemini jetbrains copilot opencode-go grok; do
  old_path="$PATH"
  PATH="$test_path"
  run_from_args "$p" >/dev/null 2>&1; code=$?
  PATH="$old_path"
  assert_eq "0" "$code" "known provider '$p': exits 0"
done

# Retired selectors fail through the strict CLI entry point.
for p in spark codex-spark codex-all; do
  out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" "$p" 2>&1); code=$?
  assert_eq "1" "$code" "retired provider '$p': exits 1"
  assert_contains "$out" "Unknown provider: $p" "retired provider '$p': names the rejected selector"
done

out=$(env PATH="$test_path" bash "$AIUSAGE_SCRIPT" --help 2>&1)
assert_not_contains "$out" "spark" "--help: omits retired Spark selectors"

run_named_providers() { printf '%s' "$*"; }
out=$(run_from_args claude codex codex)
assert_eq "claude codex" "$out" "Codex selection: preserves order and deduplicates"
