#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1
source "$(dirname "$0")/../../helpers/mock_setup.bash" || exit 1

# Browser has a Cursor session but its cookie cannot be decrypted (exit 2)
unset CURSOR_COOKIE 2>/dev/null || true
_cursor_cache_read() { return 1; }
get_cursor_cookie_from_browser() { return 2; }
_capture=$(mktemp) || exit 1
http_json() { printf 'called\n' >"$_capture"; HTTP_STATUS="500"; HTTP_BODY=""; }
out=$(fetch_cursor 2>&1) || true
assert_eq "" "$(<"$_capture")" "fetch_cursor: undecryptable cookie makes no request"
rm -f "$_capture"
assert_contains "$out" "keyring-encrypted" "fetch_cursor: undecryptable browser cookie → keyring message"
get_cursor_cookie_from_browser() { return 1; }

# Success via CURSOR_COOKIE (modern usage-summary endpoint)
set_http_response "200" '{"individualUsage":{"plan":{"totalPercentUsed":"35.0"}},"billingCycleEnd":"2026-04-28T00:00:00Z"}'
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
monthly_line=$(printf '%s\n' "$out" | grep "Monthly")
assert_contains "$monthly_line" "35%" "fetch_cursor 200: shows aggregate Monthly bar"

# Plans with split pools expose separate first-party and other-model usage.
set_http_response "200" '{"individualUsage":{"plan":{"autoPercentUsed":12,"apiPercentUsed":47,"totalPercentUsed":50}},"billingCycleEnd":"2026-04-28T00:00:00Z"}'
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
first_party_line=$(printf '%s\n' "$out" | grep "First-party")
other_line=$(printf '%s\n' "$out" | grep "Other")
assert_contains "$first_party_line" "12%" "fetch_cursor pools: shows first-party model usage"
assert_contains "$other_line" "47%" "fetch_cursor pools: shows other-model pool usage"
assert_not_contains "$out" "Monthly" "fetch_cursor pools: omits aggregate plan usage"

# On-demand usage remains useful even when the plan percentage is absent.
set_http_response "200" '{"individualUsage":{"onDemand":{"enabled":true,"used":1250,"limit":5000}},"billingCycleEnd":"2026-04-28T00:00:00Z"}'
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
assert_contains "$out" '$12.50 / $50.00' "fetch_cursor on-demand: formats credit amounts without plan percentage"
on_demand_percent=$(printf '%s\n' "$out" | awk '$1 == "On-demand" {print $NF}')
assert_eq "25%" "$on_demand_percent" "fetch_cursor on-demand: shows usage without plan percentage"

# Enterprise responses can expose individual and team pools without plan data.
set_http_response "200" '{"membershipType":"enterprise","individualUsage":{"overall":{"enabled":true,"used":7100,"limit":10000}},"teamUsage":{"pooled":{"enabled":true,"used":3600000,"limit":60000000},"onDemand":{"enabled":true,"used":150000,"limit":500000}},"billingCycleEnd":"2026-04-28T00:00:00Z"}'
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
individual_line=$(printf '%s\n' "$out" | grep "Individual")
team_pool_line=$(printf '%s\n' "$out" | grep "Team pool")
team_extra_line=$(printf '%s\n' "$out" | grep "Team extra")
assert_contains "$individual_line" "71%" "fetch_cursor enterprise: shows individual usage"
assert_contains "$team_pool_line" "6%" "fetch_cursor enterprise: shows pooled team usage"
assert_contains "$team_extra_line" "30%" "fetch_cursor enterprise: shows team on-demand usage"

# Unlimited accounts have no finite meter but still report their plan state.
set_http_response "200" '{"membershipType":"ultra","isUnlimited":true}'
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
assert_contains "$out" "ultra · unlimited" "fetch_cursor unlimited: shows membership and state"

# A valid modern response is authoritative and must not fall through to legacy APIs.
set_http_response "200" '{"unexpected":true}'
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
assert_contains "$out" "usage data is unavailable" "fetch_cursor malformed modern response: reports unavailable data"

# An unavailable modern endpoint still falls back to the legacy request quota.
http_json() {
  case "$1" in
  */api/usage-summary)
    HTTP_STATUS="404"
    HTTP_BODY=""
    ;;
  */api/auth/me)
    HTTP_STATUS="200"
    HTTP_BODY='{"sub":"user-1"}'
    ;;
  */api/usage\?user=*)
    HTTP_STATUS="200"
    HTTP_BODY='{"gpt-4":{"numRequests":25,"maxRequestUsage":100}}'
    ;;
  esac
}
CURSOR_COOKIE="fake-session-token"
out=$(fetch_cursor 2>&1) || true
unset CURSOR_COOKIE
assert_contains "$out" "25 / 100 requests" "fetch_cursor legacy fallback: shows request counts"
