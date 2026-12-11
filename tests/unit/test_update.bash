#!/usr/bin/env bash
# Unit tests: self-update command behavior.
# shellcheck source=../helpers/common.bash
source "$(dirname "$0")/../helpers/common.bash"

tmp_root=$(mktemp -d)
trap 'rm -rf "$tmp_root"; _test_summary' EXIT

mock_bin="$tmp_root/mock-bin"
mkdir -p "$mock_bin"

printf '%s\n' '#!/usr/bin/env sh' \
  'if [ "$1" = "-r" ]; then shift; fi' \
  'sed -n '\''s/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'\''' \
  >"$mock_bin/jq"

printf '%s\n' '#!/usr/bin/env sh' \
  'output=""' \
  'url=""' \
  'while [ "$#" -gt 0 ]; do' \
  '  case "$1" in' \
  '    -o) shift; output="$1" ;;' \
  '    http://*|https://*) url="$1" ;;' \
  '  esac' \
  '  shift' \
  'done' \
  'if [ -n "${MOCK_CURL_MARKER:-}" ]; then : >"$MOCK_CURL_MARKER"; fi' \
  'if [ "${MOCK_CURL_FAIL:-}" = "metadata" ] && [ -z "$output" ]; then exit 22; fi' \
  'if [ "${MOCK_CURL_FAIL:-}" = "download" ] && [ -n "$output" ]; then exit 22; fi' \
  'if [ -z "$output" ]; then' \
  '  printf '\''{"tag_name":"v%s"}'\'' "$MOCK_LATEST_VERSION"' \
  'else' \
  '  cp "$MOCK_UPDATE_SOURCE" "$output"' \
  'fi' \
  >"$mock_bin/curl"
chmod 755 "$mock_bin/jq" "$mock_bin/curl"
test_path="$mock_bin:/usr/bin:/bin"

make_versioned_script() {
  local version="$1" destination="$2"
  sed "s/^VERSION=\"[^\"]*\"/VERSION=\"$version\"/" "$AIUSAGE_SCRIPT" >"$destination"
  chmod 755 "$destination"
}

# ── version comparison ───────────────────────────────────

assert_exit_0 "version comparison: major is newer" version_is_newer "1.0.0" "0.99.99"
assert_exit_1 "version comparison: equal is not newer" version_is_newer "0.2.0" "0.2.0"
assert_exit_1 "version comparison: malformed is not newer" version_is_newer "latest" "0.2.0"

# ── command validation ───────────────────────────────────

installed="$tmp_root/arguments/aiusage"
curl_marker="$tmp_root/curl-called"
mkdir -p "$(dirname "$installed")"
make_versioned_script "0.2.0" "$installed"

env PATH="$test_path" MOCK_CURL_MARKER="$curl_marker" bash "$installed" update --help >/dev/null 2>&1
assert_eq "0" "$?" "update help: exits 0"

env PATH="$test_path" MOCK_CURL_MARKER="$curl_marker" bash "$installed" update unexpected >/dev/null 2>&1
assert_eq "1" "$?" "update extra argument: exits 1"

env PATH="$test_path" MOCK_CURL_MARKER="$curl_marker" bash "$installed" claude update >/dev/null 2>&1
assert_eq "1" "$?" "update mixed with provider: exits 1"
if [[ ! -e "$curl_marker" ]]; then
  pass "update help and invalid arguments: do not access the network"
else
  fail "update help and invalid arguments: do not access the network" "curl was called"
fi

# ── newer release ────────────────────────────────────────

installed="$tmp_root/newer/aiusage"
download="$tmp_root/release-aiusage"
mkdir -p "$(dirname "$installed")"
make_versioned_script "0.2.0" "$installed"
make_versioned_script "0.2.1" "$download"

env PATH="$test_path" MOCK_LATEST_VERSION="0.2.1" MOCK_UPDATE_SOURCE="$download" \
  bash "$installed" update >/dev/null 2>&1
assert_eq "0" "$?" "update newer: exits 0"
assert_eq "aiusage 0.2.1" "$(env PATH="$test_path" bash "$installed" --version)" "update newer: replaces installed script"

# ── older release ────────────────────────────────────────

installed="$tmp_root/older/aiusage"
mkdir -p "$(dirname "$installed")"
make_versioned_script "0.3.0" "$installed"

env PATH="$test_path" MOCK_LATEST_VERSION="0.2.1" MOCK_UPDATE_SOURCE="$download" \
  bash "$installed" update >/dev/null 2>&1
assert_eq "0" "$?" "update older: exits 0"
assert_eq "aiusage 0.3.0" "$(env PATH="$test_path" bash "$installed" --version)" "update older: preserves installed script"

# ── failed and invalid downloads ─────────────────────────

installed="$tmp_root/failure/aiusage"
invalid_download="$tmp_root/invalid-aiusage"
mkdir -p "$(dirname "$installed")"
make_versioned_script "0.2.0" "$installed"
printf '%s\n' '#!/usr/bin/env bash' 'VERSION="0.2.1"' 'this is not valid bash (' >"$invalid_download"

env PATH="$test_path" MOCK_LATEST_VERSION="0.2.1" MOCK_UPDATE_SOURCE="$download" MOCK_CURL_FAIL="download" \
  bash "$installed" update >/dev/null 2>&1
assert_eq "1" "$?" "update download failure: exits 1"
assert_eq "aiusage 0.2.0" "$(env PATH="$test_path" bash "$installed" --version)" "update download failure: preserves installed script"

env PATH="$test_path" MOCK_LATEST_VERSION="0.2.1" MOCK_UPDATE_SOURCE="$invalid_download" \
  bash "$installed" update >/dev/null 2>&1
assert_eq "1" "$?" "update invalid download: exits 1"
assert_eq "aiusage 0.2.0" "$(env PATH="$test_path" bash "$installed" --version)" "update invalid download: preserves installed script"
