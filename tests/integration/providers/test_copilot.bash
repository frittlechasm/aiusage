#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1
source "$(dirname "$0")/../../helpers/mock_setup.bash" || exit 1

# Legacy request-based plan: percent_remaining=70 → 30% used for Premium.
unset COPILOT_GITHUB_TOKEN 2>/dev/null || true
set_http_response "200" '{"copilot_plan":"copilot_pro","quota_snapshots":{"premium_interactions":{"percent_remaining":70.0,"unlimited":false},"chat":{"percent_remaining":80.0,"unlimited":false}},"quota_reset_date":"2026-04-01"}'
_copilot_resolve_token() { printf "fake-token"; }
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "Premium"    "fetch_copilot legacy: shows Premium bar"
assert_contains "$out" "30%"        "fetch_copilot legacy: Premium 30% used (100-70)"

# Token-based plan: the premium_interactions snapshot represents AI Credits.
set_http_response "200" '{"copilot_plan":"copilot_pro","token_based_billing":true,"quota_reset_date_utc":"2026-08-01T00:00:00Z","quota_snapshots":{"premium_interactions":{"entitlement":1500,"quota_remaining":1125,"remaining":1125,"percent_remaining":75.0,"unlimited":false,"overage_count":0,"overage_permitted":true},"chat":{"unlimited":true},"completions":{"unlimited":true}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "AI Credits"       "fetch_copilot credits: shows AI Credits bar"
assert_contains "$out" "375 / 1500 credits" "fetch_copilot credits: shows consumed and included credits"
assert_not_contains "$out" "Chat"         "fetch_copilot credits: hides unlimited Chat quota"
assert_not_contains "$out" "reset: --"    "fetch_copilot credits: parses quota_reset_date_utc"

# Credits can exceed the included entitlement without double-counting a negative balance.
set_http_response "200" '{"copilot_plan":"copilot_pro","token_based_billing":true,"quota_snapshots":{"premium_interactions":{"entitlement":1500,"quota_remaining":-25,"remaining":-25,"percent_remaining":0,"unlimited":false,"overage_count":25,"overage_permitted":true,"quota_reset_at":1785542400}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "1525 / 1500 credits" "fetch_copilot credits overage: includes overage consumption"

# Fractional model usage is rounded without exposing floating-point artifacts.
set_http_response "200" '{"copilot_plan":"copilot_pro","token_based_billing":true,"quota_snapshots":{"premium_interactions":{"entitlement":300,"quota_remaining":287.4,"remaining":287.4,"percent_remaining":95.8,"unlimited":false,"overage_count":0}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "12.6 / 300 credits"   "fetch_copilot credits: formats fractional consumption"

# When both snapshots contain data, premium_interactions is authoritative.
set_http_response "200" '{"copilot_plan":"copilot_pro","quota_snapshots":{"premium_models":{"token_based_billing":false,"entitlement":100,"quota_remaining":90,"percent_remaining":90,"unlimited":false},"premium_interactions":{"token_based_billing":true,"entitlement":500,"quota_remaining":300,"percent_remaining":60,"unlimited":false}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "200 / 500 credits" "fetch_copilot snapshot selection: prefers premium_interactions amounts"

# An explicit root billing mode takes precedence over the selected snapshot.
set_http_response "200" '{"copilot_plan":"copilot_pro","token_based_billing":false,"quota_snapshots":{"premium_interactions":{"token_based_billing":true,"percent_remaining":60,"unlimited":false}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "Premium" "fetch_copilot billing mode: preserves explicit root false"

# Some clients expose the credits quota as premium_models with a snapshot flag.
set_http_response "200" '{"copilot_plan":"copilot_pro_plus","quota_reset_date_utc":"","quota_snapshots":{"premium_models":{"token_based_billing":true,"entitlement":7000,"quota_remaining":5250,"remaining":5250,"percent_remaining":75,"unlimited":false,"overage_count":0,"quota_reset_at":1785542400}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "1750 / 7000 credits" "fetch_copilot premium_models: shows credit consumption"
assert_not_contains "$out" "reset: --"        "fetch_copilot premium_models: skips empty reset fields"

# Free/limited plans expose Chat and Completions rather than premium usage.
set_http_response "200" '{"copilot_plan":"individual","quota_snapshots":{"chat":{"entitlement":50,"remaining":40,"percent_remaining":80,"unlimited":false},"completions":{"entitlement":2000,"remaining":1500,"percent_remaining":75,"unlimited":false}},"limited_user_reset_date":"2026-08-01"}'
out=$(fetch_copilot 2>&1) || true
quota_rows=$(printf '%s\n' "$out" | awk '
  $1 == "Chat" || $1 == "Completions" || $1 == "Premium" || ($1 == "AI" && $2 == "Credits") {print $1, $NF}
')
assert_eq $'Chat 20%\nCompletions 25%' "$quota_rows" "fetch_copilot limited snapshots: shows only Chat and Completions usage"

# Legacy limited-user Chat fallback derives usage from monthly and remaining counts.
set_http_response "200" '{"copilot_plan":"individual","monthly_quotas":{"chat":50},"limited_user_quotas":{"chat":40},"limited_user_reset_date":"2026-08-01"}'
out=$(fetch_copilot 2>&1) || true
chat_line=$(printf '%s\n' "$out" | grep "Chat")
assert_contains "$chat_line" "20%" "fetch_copilot limited fallback: derives Chat usage"

# Unlimited or organization-managed plans without trackable quotas show the plan.
set_http_response "200" '{"copilot_plan":"business","access_type_sku":"copilot_business","token_based_billing":true,"quota_snapshots":{"premium_interactions":{"unlimited":true}}}'
out=$(fetch_copilot 2>&1) || true
assert_contains "$out" "copilot business" "fetch_copilot unlimited: formats plan SKU"
assert_not_contains "$out" "%" "fetch_copilot unlimited: omits untracked usage"
