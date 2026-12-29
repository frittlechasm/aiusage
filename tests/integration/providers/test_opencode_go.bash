#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1
source "$(dirname "$0")/../../helpers/mock_setup.bash" || exit 1

# Respect XDG_DATA_HOME and ignore credentials with the wrong auth type.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/xdg/opencode"
printf '{"opencode-go":{"type":"oauth","key":"wrong-type"}}' >"$_tmp/xdg/opencode/auth.json"
key=$(HOME="$_tmp" XDG_DATA_HOME="$_tmp/xdg" OPENCODE_GO_API_KEY= OPENCODE_API_KEY= _opencode_go_resolve_key) || true
assert_eq "" "$key" "opencode-go auth: rejects non-API credentials"
printf '{"opencode-go":{"type":"api","key":"xdg-key"}}' >"$_tmp/xdg/opencode/auth.json"
key=$(HOME="$_tmp" XDG_DATA_HOME="$_tmp/xdg" OPENCODE_GO_API_KEY= OPENCODE_API_KEY= _opencode_go_resolve_key)
rm -rf "$_tmp"
assert_eq "xdg-key" "$key" "opencode-go auth: respects XDG_DATA_HOME"

# A dedicated opencode-go entry wins over the generic one, and broken entries fall back.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.local/share/opencode"
printf '{"opencode-go":{"type":"api","key":"go-key"},"opencode":{"type":"api","key":"login-key"}}' >"$_tmp/.local/share/opencode/auth.json"
key=$(HOME="$_tmp" XDG_DATA_HOME= OPENCODE_GO_API_KEY= OPENCODE_API_KEY= _opencode_go_resolve_key)
assert_eq "go-key" "$key" "opencode-go auth: dedicated entry takes precedence over login entry"

printf '{"opencode-go":{"type":"api","key":""},"opencode":{"type":"api","key":"login-key"}}' >"$_tmp/.local/share/opencode/auth.json"
key=$(HOME="$_tmp" XDG_DATA_HOME= OPENCODE_GO_API_KEY= OPENCODE_API_KEY= _opencode_go_resolve_key)
assert_eq "login-key" "$key" "opencode-go auth: empty dedicated key falls back to login entry"
printf '{"opencode-go":"not-an-object","opencode":{"type":"api","key":"login-key"}}' >"$_tmp/.local/share/opencode/auth.json"
key=$(HOME="$_tmp" XDG_DATA_HOME= OPENCODE_GO_API_KEY= OPENCODE_API_KEY= _opencode_go_resolve_key)
assert_eq "login-key" "$key" "opencode-go auth: non-object dedicated entry falls back to login entry"
rm -rf "$_tmp"

# The provider-specific environment variable wins over the official shared name.
specific_key_fixture="specific-key"
shared_key_fixture="shared-key"
key=$(OPENCODE_GO_API_KEY="$specific_key_fixture" OPENCODE_API_KEY="$shared_key_fixture" _opencode_go_resolve_key)
assert_eq "$specific_key_fixture" "$key" "opencode-go auth: provider-specific env key takes precedence"
key=$(OPENCODE_GO_API_KEY= OPENCODE_API_KEY="$shared_key_fixture" _opencode_go_resolve_key)
assert_eq "$shared_key_fixture" "$key" "opencode-go auth: supports OPENCODE_API_KEY"

# Request contract: public endpoint with Bearer authentication.
opencode_key_fixture="fake-key"
_capture=$(mktemp)
http_json() {
  printf '%s\n' "$@" >"$_capture"
  HTTP_STATUS="200"
  HTTP_BODY='{"usage":{"rolling":{"percent":12,"resetsAt":"2026-09-01T02:00:00Z"}}}'
}
OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go >/dev/null 2>&1 || true
request=$(<"$_capture")
rm -f "$_capture"
assert_contains "$request" "https://opencode.ai/zen/go/v1/usage" "fetch_opencode_go request: uses public usage endpoint"
assert_contains "$request" "Authorization: Bearer $opencode_key_fixture" "fetch_opencode_go request: sends Bearer key"

# All authoritative windows are rendered, including an explicit zero.
set_http_response "200" '{"usage":{"rolling":{"status":"ok","percent":12.5,"resetsAt":"2026-09-01T02:00:00Z"},"weekly":{"status":"ok","percent":47,"resetsAt":"2026-09-08T00:00:00Z"},"monthly":{"status":"ok","percent":0,"resetsAt":"2026-10-01T00:00:00Z"}},"useBalance":false}'
out=$(OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
rolling_line=$(printf '%s\n' "$out" | awk '$1 == "5h"')
weekly_line=$(printf '%s\n' "$out" | awk '$1 == "Weekly"')
monthly_percent=$(printf '%s\n' "$out" | awk '$1 == "Monthly" {print $NF}')
assert_contains "$rolling_line" "12%" "fetch_opencode_go 200: shows rolling 5h usage"
assert_contains "$weekly_line"  "47%" "fetch_opencode_go 200: shows weekly usage"
assert_eq "0%" "$monthly_percent" "fetch_opencode_go 200: preserves zero monthly usage"

# Optional windows stay aligned: a missing window is omitted, not padded.
set_http_response "200" '{"usage":{"rolling":{"percent":9,"resetsAt":"2026-09-01T02:00:00Z"},"monthly":{"percent":31,"resetsAt":"2026-10-01T00:00:00Z"}}}'
out=$(OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
assert_not_contains "$out" "Weekly" "fetch_opencode_go partial: omits missing weekly window"
rolling_percent=$(printf '%s\n' "$out" | awk '$1 == "5h" {print $NF}')
assert_eq "9%" "$rolling_percent" "fetch_opencode_go partial: keeps rolling usage"
assert_contains "$out" "31%" "fetch_opencode_go partial: shows monthly usage"

# Undocumented response shapes are ignored rather than guessed at.
set_http_response "200" '{"rollingUsage":{"usagePercent":9,"resetInSec":1200}}'
out=$(OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
assert_contains "$out" "usage data is unavailable" "fetch_opencode_go legacy shape: ignored"

# A rate-limited window still shows its percent, with the state surfaced.
set_http_response "200" '{"usage":{"rolling":{"status":"rate-limited","percent":100,"resetsAt":"2026-09-01T02:00:00Z"},"weekly":{"status":"ok","percent":10,"resetsAt":"2026-09-08T00:00:00Z"}}}'
out=$(OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
rolling_line=$(printf '%s\n' "$out" | awk '$1 == "5h"')
assert_contains "$rolling_line" "100%" "fetch_opencode_go rate-limited: keeps rolling usage"
assert_contains "$rolling_line" "rate limited" "fetch_opencode_go rate-limited: surfaces the status"
weekly_line=$(printf '%s\n' "$out" | grep "Weekly")
assert_contains "$weekly_line" "Weekly" "fetch_opencode_go rate-limited: weekly window present"
assert_not_contains "$weekly_line" "rate limited" "fetch_opencode_go rate-limited: ok windows stay unannotated"

# A window without a usable reset does not abort the remaining windows.
# Runs under explicit errexit because production invokes fetches with set -e.
# No '|| true' here: it would put the substitution in an errexit-ignored
# context, making the inner 'set -e' inert on bash >= 4.4.
set_http_response "200" '{"usage":{"rolling":{"status":"ok","percent":5},"weekly":{"status":"ok","percent":10,"resetsAt":"2026-09-08T00:00:00Z"}}}'
out=$(
  set -e
  LC_ALL=C TZ=UTC OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1
)
rolling_percent=$(printf '%s\n' "$out" | awk '$1 == "5h" {print $NF}')
weekly_percent=$(printf '%s\n' "$out" | awk '$1 == "Weekly" {print $NF}')
reset_lines=$(printf '%s\n' "$out" | awk '
  $1 == "5h" || $1 == "Weekly" {label = $1}
  $1 ~ /reset:$/ {print label, $2, $3, $4}
')
assert_eq "5%" "$rolling_percent" "fetch_opencode_go missing reset: keeps rolling usage"
assert_eq "10%" "$weekly_percent" "fetch_opencode_go missing reset: later usage still renders"
assert_eq "Weekly Sep 08 12:00AM" "$reset_lines" "fetch_opencode_go missing reset: renders only the weekly reset"

# Authentication and response-shape errors are distinct.
# 401 with a key from the environment points at the environment variable.
set_http_response "401" ""
invalid_key_fixture="expired-key"
out=$(OPENCODE_GO_API_KEY="$invalid_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
assert_contains "$out" "API key is invalid — check OPENCODE_GO_API_KEY" "fetch_opencode_go 401 env key: reports invalid env key"

# 401 with no environment key points at opencode auth login.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.local/share/opencode"
printf '{"opencode-go":{"type":"api","key":"file-key"}}' >"$_tmp/.local/share/opencode/auth.json"
out=$(HOME="$_tmp" XDG_DATA_HOME= OPENCODE_GO_API_KEY= OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
rm -rf "$_tmp"
assert_contains "$out" "API key is invalid — run: opencode auth login" "fetch_opencode_go 401 file key: reports invalid file key"

set_http_response "403" ""
out=$(OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
assert_contains "$out" "no OpenCode Go subscription" "fetch_opencode_go 403: subscription message"

set_http_response "200" ''
out=$(OPENCODE_GO_API_KEY="$opencode_key_fixture" OPENCODE_API_KEY= fetch_opencode_go 2>&1) || true
assert_contains "$out" "usage data is unavailable" "fetch_opencode_go empty 200: unavailable, not HTTP failure"
