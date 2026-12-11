#!/usr/bin/env bash
# Unit tests: calculate_percent, calculate_used_percent_from_remaining,
# numeric_or, percent_remaining_of
# shellcheck source=../helpers/common.bash
source "$(dirname "$0")/../helpers/common.bash"

# ── calculate_percent ─────────────────────────────────────

assert_eq "67"  "$(calculate_percent 2 3)"       "calculate_percent: 2/3 rounds to 67"
assert_eq "42"  "$(calculate_percent 0 0 42)"    "calculate_percent: 0/0 uses custom fallback"

# ── calculate_used_percent_from_remaining ─────────────────

assert_eq "75"  "$(calculate_used_percent_from_remaining 25)"       "used_from_remaining: 25 remaining → 75 used"
assert_eq "7"   "$(calculate_used_percent_from_remaining 'null' 7)" "used_from_remaining: null uses fallback"

# ── numeric_or ────────────────────────────────────────────

assert_eq "9"    "$(numeric_or abc 9)"        "numeric_or: garbage uses fallback"
assert_eq ""     "$(numeric_or abc '')"       "numeric_or: empty fallback stays empty"
assert_eq "8"    "$(numeric_or 08 9)"         "numeric_or: leading zeros stripped (octal-safe)"
assert_eq "-9.5" "$(numeric_or -09.5 9)"      "numeric_or: leading zeros stripped on negatives"
assert_eq "0"    "$(numeric_or 00 9)"         "numeric_or: bare zero stays zero"

# ── percent_remaining_of ──────────────────────────────────

assert_eq "50.0" "$(percent_remaining_of 100 50)"     "percent_remaining_of: half remaining"
assert_eq ""     "$(percent_remaining_of 0 50)"       "percent_remaining_of: zero entitlement → empty"

# ── copilot_expand_reset ──────────────────────────────────

assert_eq "2026-09-01T00:00:00Z" "$(copilot_expand_reset utc 2026-09-01)"  "expand_reset: date-only utc anchored to UTC"
assert_eq "2026-09-01T00:00:00"  "$(copilot_expand_reset local 2026-09-01)" "expand_reset: date-only local stays naive"
assert_eq "2026-09-01T10:30:00Z" "$(copilot_expand_reset utc '2026-09-01T10:30:00Z')" "expand_reset: datetime passes through"

# ── strict-mode safety for untrusted values ───────────────
# Production invokes these helpers under set -euo pipefail; malformed API
# strings must fall back instead of crashing or evaluating as expressions.

out=$(
  set -e
  calculate_percent "abc" ";system(\"echo pwned\")" "7" >/dev/null
  calculate_used_percent_from_remaining '$(id)' "4" >/dev/null
  percent_remaining_of '`id`' 'x' >/dev/null
  printf "OK\n"
)
assert_contains "$out" "OK" "untrusted input: strict-mode helpers survive malformed values"
assert_eq "7"  "$(calculate_percent 'abc' 'def' 7)"   "calculate_percent: non-numeric operands use fallback"
assert_eq "8"  "$(calculate_used_percent_from_remaining 'abc' 8)" "used_from_remaining: non-numeric uses fallback"
