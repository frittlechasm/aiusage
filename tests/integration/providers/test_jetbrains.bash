#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1

# With valid quota XML file (sleep 0.25 is inside fetch_jetbrains — expected)
_jb_file=$(mktemp)
cat > "$_jb_file" << 'EOF'
<application>
  <component name="AIAssistantQuotaManager2">
    <option name="quotaInfo" value="{&quot;current&quot;: 150000, &quot;maximum&quot;: 1000000, &quot;topUpQuota&quot;: {&quot;current&quot;: 250000, &quot;maximum&quot;: 1000000}}"/>
    <option name="nextRefill" value="{&quot;tariff&quot;: {&quot;duration&quot;: &quot;P30D&quot;}}"/>
  </component>
</application>
EOF
find_jetbrains_quota_file() { printf "%s" "$_jb_file"; }
out=$(fetch_jetbrains 2>&1) || true
rm -f "$_jb_file"
assert_contains "$out" "30d"         "fetch_jetbrains: labels the tariff duration"
assert_contains "$out" "15%"         "fetch_jetbrains: shows 15% tariff usage"
assert_contains "$out" "1.5 / 10"    "fetch_jetbrains: converts raw tariff quota to credits"
topup_line=$(printf '%s\n' "$out" | grep "Top-up")
assert_contains "$topup_line" "25%"  "fetch_jetbrains: shows top-up usage"
assert_contains "$out" "2.5 / 10 credits" "fetch_jetbrains: converts top-up amounts to credits"

# Accounts without purchased top-ups omit the optional top-up section.
_jb_file=$(mktemp)
cat > "$_jb_file" << 'EOF'
<application>
  <component name="AIAssistantQuotaManager2">
    <option name="quotaInfo" value="{&quot;current&quot;: 150000, &quot;maximum&quot;: 1000000, &quot;until&quot;: 1745000000}"/>
    <option name="nextRefill" value="{&quot;tariff&quot;: {&quot;duration&quot;: &quot;P30D&quot;}}"/>
  </component>
</application>
EOF
find_jetbrains_quota_file() { printf "%s" "$_jb_file"; }
out=$(fetch_jetbrains 2>&1) || true
rm -f "$_jb_file"
assert_not_contains "$out" "Top-up" "fetch_jetbrains: omits unavailable top-up quota"
