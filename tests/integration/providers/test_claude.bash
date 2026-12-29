#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1
source "$(dirname "$0")/../../helpers/mock_setup.bash" || exit 1

_ORIG_HOME="$HOME"

# Claude's usage response carries reset grants separately from usage windows.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.claude"
printf '{"claudeAiOauth":{"accessToken":"fake-token"}}' > "$_tmp/.claude/.credentials.json"
set_http_response "200" '{"five_hour":{"utilization":25},"seven_day":{"utilization":50},"cedar_ember":{"eligible":true,"grants":[{"resets_left":2,"ends_at":"2030-10-22T00:00:00Z"},{"resets_left":1,"ends_at":"2030-11-22T00:00:00Z"},{"resets_left":0,"ends_at":"2030-09-22T00:00:00Z"},{"resets_left":1,"ends_at":null}]},"extra_usage":{"is_enabled":true,"utilization":25,"used_credits":500,"monthly_limit":2000}}'
http_json() {
  if [[ "$1" == "https://api.anthropic.com/api/oauth/usage?cedar_ember=1" ]]; then
    HTTP_STATUS="$_MOCK_HTTP_STATUS"
    HTTP_BODY="$_MOCK_HTTP_BODY"
  else
    HTTP_STATUS="404"
    HTTP_BODY=""
  fi
}
HOME="$_tmp"
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
assert_contains "$out" "banked: 4 resets" "fetch_claude banked resets: counts grants without an expiry"
assert_contains "$out" "banked(2): $(format_epoch_local "$(normalize_epoch '2030-10-22T00:00:00Z')")" "fetch_claude banked resets: repeats expiry for each available reset"
assert_contains "$out" "banked(3): $(format_epoch_local "$(normalize_epoch '2030-11-22T00:00:00Z')")" "fetch_claude banked resets: shows later expiry"
assert_contains "$out" '$5.00 / $20.00' "fetch_claude banked resets: keeps extra usage credits"

set_http_response "200" '{"cedar_ember":{"grants":[]}}'
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
assert_contains "$out" "banked: 0 resets" "fetch_claude banked resets: shows explicit zero inventory"

set_http_response "200" '{"cedar_ember":{"grants":[{"resets_left":"bad","ends_at":"2030-10-22T00:00:00Z"}]}}'
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_not_contains "$out" "banked:" "fetch_claude banked resets: rejects malformed inventory"

# HTTP 200: current limits array without a Fable allowance
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.claude"
printf '{"claudeAiOauth":{"accessToken":"fake-token"}}' > "$_tmp/.claude/.credentials.json"
set_http_response "200" '{"five_hour":{"utilization":"50.0"},"seven_day":{"utilization":"30.0"},"limits":[{"kind":"session","group":"session","percent":95,"scope":null},{"kind":"weekly_all","group":"weekly","percent":90,"scope":null}]}'
HOME="$_tmp"
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_not_contains "$out" "Fable" "fetch_claude 200: ignores unscoped current limits"
assert_not_contains "$out" "banked:" "fetch_claude 200: omits unavailable banked reset data"
five_hour_line=$(printf '%s\n' "$out" | awk '$1 == "5h"')
weekly_line=$(printf '%s\n' "$out" | awk '$1 == "Weekly"')
assert_contains "$five_hour_line" "50%" "fetch_claude flat fields: take precedence over structured session"
assert_contains "$weekly_line" "30%" "fetch_claude flat fields: take precedence over structured weekly"

# Structured limits are the fallback when flat usage windows are absent.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.claude"
printf '{"claudeAiOauth":{"accessToken":"fake-token"}}' > "$_tmp/.claude/.credentials.json"
set_http_response "200" '{"limits":[{"kind":"session","utilization":42,"resetsAt":"2026-07-25T12:00:00Z"},{"kind":"weekly_all","percent":31,"resets_at":"2026-07-30T00:00:00Z"},{"kind":"weekly_scoped","utilization":17,"resetsAt":"2026-07-30T00:00:00Z","scope":{"model":{"displayName":"Claude 3.5 Fable"}}}]}'
HOME="$_tmp"
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
five_hour_line=$(printf '%s\n' "$out" | awk '$1 == "5h"')
weekly_line=$(printf '%s\n' "$out" | awk '$1 == "Weekly"')
fable_line=$(printf '%s\n' "$out" | awk '$1 == "Fable"')
assert_contains "$five_hour_line" "42%" "fetch_claude structured limits: reads session utilization"
assert_contains "$weekly_line" "31%" "fetch_claude structured limits: reads weekly percent"
assert_contains "$fable_line" "17%" "fetch_claude structured limits: reads Fable utilization"
reset_count=$(printf '%s\n' "$out" | awk '$1 ~ /reset:$/ && $2 !~ /^--/ && NF > 2 {count++} END {print count+0}')
assert_eq "3" "$reset_count" "fetch_claude structured limits: renders resets for all three windows"

# Camel-case flat windows remain compatible with newer response spellings.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.claude"
printf '{"claudeAiOauth":{"accessToken":"fake-token"}}' > "$_tmp/.claude/.credentials.json"
set_http_response "200" '{"fiveHour":{"utilization":22,"resetsAt":"2026-07-25T12:00:00Z"},"sevenDay":{"utilization":44,"resetsAt":"2026-07-30T00:00:00Z"}}'
HOME="$_tmp"
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
five_hour_line=$(printf '%s\n' "$out" | awk '$1 == "5h"')
weekly_line=$(printf '%s\n' "$out" | awk '$1 == "Weekly"')
assert_contains "$five_hour_line" "22%" "fetch_claude flat aliases: reads fiveHour"
assert_contains "$weekly_line" "44%" "fetch_claude flat aliases: reads sevenDay"
reset_count=$(printf '%s\n' "$out" | awk '$1 ~ /reset:$/ && $2 !~ /^--/ && NF > 2 {count++} END {print count+0}')
assert_eq "2" "$reset_count" "fetch_claude flat aliases: renders both resetsAt values"

# Malformed flat windows must not suppress valid structured limits.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.claude"
printf '{"claudeAiOauth":{"accessToken":"fake-token"}}' > "$_tmp/.claude/.credentials.json"
set_http_response "200" '{"five_hour":"invalid","seven_day":[],"limits":[{"kind":"session","percent":18},{"kind":"weekly_all","percent":27}]}'
HOME="$_tmp"
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_contains "$out" "18%" "fetch_claude malformed flat windows: preserves structured session"
weekly_percent=$(printf '%s\n' "$out" | awk '$1 == "Weekly" {print $NF}')
assert_eq "27%" "$weekly_percent" "fetch_claude malformed flat windows: preserves structured weekly usage"

# A present Fable allowance remains visible when none of it has been used.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.claude"
printf '{"claudeAiOauth":{"accessToken":"fake-token"}}' > "$_tmp/.claude/.credentials.json"
set_http_response "200" '{"five_hour":{"utilization":"50.0"},"seven_day":{"utilization":"30.0"},"limits":[{"kind":"weekly_scoped","group":"weekly","percent":0,"resets_at":"2026-07-30T00:00:00Z","scope":{"model":{"display_name":"Claude Fable 5"}}}]}'
HOME="$_tmp"
out=$(macos_keychain_read() { return 1; }; fetch_claude 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
fable_percent=$(printf '%s\n' "$out" | awk '$1 == "Fable" {print $NF}')
assert_eq "0%" "$fable_percent" "fetch_claude 200: shows zero Fable usage"
