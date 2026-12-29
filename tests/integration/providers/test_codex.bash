#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1
source "$(dirname "$0")/../../helpers/mock_setup.bash" || exit 1

_ORIG_HOME="$HOME"

unset CODEX_HOME

# HTTP 200 with banked reset inventory; applicable count is zero until a limit is reached.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.codex"
printf '{"tokens":{"access_token":"fake","account_id":"fake-id"}}' > "$_tmp/.codex/auth.json"
set_http_response "200" '{"rate_limit":{"primary_window":{"used_percent":"45.0"},"secondary_window":{"used_percent":"20.0"}},"rate_limit_reset_credits":{"available_count":3,"applicable_available_count":0}}'
HOME="$_tmp"
out=$(fetch_codex 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_contains "$out" "banked: 3 resets" "fetch_codex banked resets: shows available inventory separately"

# The detailed reset-credit response supplies every available expiry.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.codex"
printf '{"tokens":{"access_token":"fake","account_id":"fake-id"}}' > "$_tmp/.codex/auth.json"
_codex_first_expiry=1900090060
_codex_later_expiry=1900180060
_codex_usage_body='{"rate_limit":{"primary_window":{"used_percent":"45.0"}},"rate_limit_reset_credits":{"available_count":2}}'
_codex_banked_body=$(printf '{"credits":[{"status":"available","expires_at":%s},{"status":"redeemed","expires_at":%s},{"status":"available","expires_at":%s}]}' \
  "$_codex_first_expiry" "1900000060" "$_codex_later_expiry")
http_json() {
  case "$1" in
  */rate-limit-reset-credits)
    HTTP_STATUS="200"
    HTTP_BODY="$_codex_banked_body"
    ;;
  *)
    HTTP_STATUS="200"
    HTTP_BODY="$_codex_usage_body"
    ;;
  esac
}
HOME="$_tmp"
out=$(fetch_codex 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_contains "$out" "banked(1): $(format_epoch_local "$_codex_first_expiry")" "fetch_codex banked expiry: shows the first available expiry and omits redeemed"
assert_contains "$out" "banked(2): $(format_epoch_local "$_codex_later_expiry")" "fetch_codex banked expiry: shows the second available expiry"

# HTTP 200 with the temporary weekly-only response shape
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.codex"
printf '{"tokens":{"access_token":"fake","account_id":"fake-id"}}' > "$_tmp/.codex/auth.json"
set_http_response "200" '{"rate_limit":{"primary_window":{"used_percent":4,"limit_window_seconds":604800,"reset_at":1784524085},"secondary_window":null}}'
HOME="$_tmp"
out=$(fetch_codex 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
weekly_line=$(printf '%s\n' "$out" | awk '$1 == "Weekly"')
assert_contains "$weekly_line" "4%" "fetch_codex weekly-only: labels primary window from duration"
assert_eq "" "$(printf '%s\n' "$out" | awk '$1 == "5h"')" "fetch_codex weekly-only: omits the absent 5h window"
assert_not_contains "$out" "100%" "fetch_codex weekly-only: does not parse reset timestamps as usage"
assert_contains "$out" "reset: $(format_epoch_local 1784524085) (" "fetch_codex weekly-only: preserves reset timestamps after empty fields"

# Relative reset durations are resolved from one request-time reference epoch.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.codex"
printf '{"tokens":{"access_token":"fake","account_id":"fake-id"}}' > "$_tmp/.codex/auth.json"
set_http_response "200" '{"rate_limit":{"primary_window":{"used_percent":45,"reset_at":2100000000,"reset_after_seconds":60},"secondary_window":{"used_percent":20,"reset_after_seconds":120}}}'
out=$(
  date() {
    if [[ "$#" -eq 1 && "$1" == "+%s" ]]; then
      printf '2000000000\n'
    else
      command date "$@"
    fi
  }
  draw_reset() { printf 'reset_epoch=%s\n' "$1"; }
  HOME="$_tmp"
  fetch_codex 2>&1
) || true
rm -rf "$_tmp"
assert_contains "$out" "reset_epoch=2100000000" "fetch_codex relative resets: prefers absolute primary reset"
assert_contains "$out" "reset_epoch=2000000120" "fetch_codex relative resets: resolves secondary reset"

# Historical Spark limits are ignored while primary usage and credits still render.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.codex"
printf '{"tokens":{"access_token":"fake","account_id":"fake-id"}}' > "$_tmp/.codex/auth.json"
set_http_response "200" '{"rate_limit":{"primary_window":{"used_percent":"45.0","reset_at":"2026-03-28T12:00:00Z"},"secondary_window":{"used_percent":"20.0","reset_at":"2026-04-04T00:00:00Z"}},"additional_rate_limits":[{"limit_name":"GPT-5.3-Codex-Spark","metered_feature":"codex_spark","rate_limit":{"primary_window":{"used_percent":"15.0","reset_at":"2026-03-28T13:00:00Z"},"secondary_window":{"used_percent":"5.0","reset_at":"2026-04-05T00:00:00Z"}}}],"credits":{"has_credits":true,"balance":"12","unlimited":false}}'
HOME="$_tmp"
out=$(fetch_codex 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_not_contains "$out" "Spark" "fetch_codex 200: omits retired Spark labels"
assert_not_contains "$out" "banked:" "fetch_codex 200: omits unavailable banked reset data"
assert_contains "$out" "45%" "fetch_codex 200: retains primary usage with retired limits"
weekly_line=$(printf '%s\n' "$out" | awk '$1 == "Weekly"')
assert_contains "$weekly_line" "20%" "fetch_codex 200: retains secondary weekly usage"
assert_contains "$out" "12 credits available" "fetch_codex 200: shows credit balance"

# Explicit zero balances remain visible for both types of credits.
_tmp=$(mktemp -d)
mkdir -p "$_tmp/.codex"
printf '{"tokens":{"access_token":"fake","account_id":"fake-id"}}' > "$_tmp/.codex/auth.json"
set_http_response "200" '{"rate_limit":{"primary_window":{"used_percent":"45.0"},"secondary_window":{"used_percent":"20.0"}},"credits":{"has_credits":true,"balance":"0","unlimited":false},"rate_limit_reset_credits":{"available_count":0,"applicable_available_count":0}}'
HOME="$_tmp"
out=$(fetch_codex 2>&1) || true
HOME="$_ORIG_HOME"; rm -rf "$_tmp"
assert_contains "$out" "0 credits available" "fetch_codex 200: shows exhausted credit balance"
assert_contains "$out" "banked: 0 resets" "fetch_codex 200: shows explicit zero reset inventory"
