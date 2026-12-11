#!/usr/bin/env bash
# Unit tests: draw_bar, draw_unavailable, draw_error, draw_http_error
# Colors are empty in non-TTY test context, making bar content predictable.
# shellcheck source=../helpers/common.bash
source "$(dirname "$0")/../helpers/common.bash"

# ── draw_bar ──────────────────────────────────────────────
# BAR_WIDTH=20; filled = percent * 20 / 100; empty = 20 - filled

out=$(GREEN= DIM= RESET= draw_bar "Weekly" 30)
assert_contains "$out" "30%"                    "draw_bar: shows 30%"
# 30% of 20 = 6 filled, 14 empty
assert_contains "$out" "██████░░░░░░░░░░░░░░"  "draw_bar 30%: 6 filled + 14 empty"

# Clamping
out=$(draw_bar "5h" -5)
assert_eq "0%" "$(printf '%s\n' "$out" | awk '{ print $NF }')" "draw_bar: negative clamped to 0"

out=$(draw_bar "5h" 150)
assert_contains "$out" "100%"                   "draw_bar: over 100 clamped to 100"
assert_contains "$out" "████████████████████"  "draw_bar over 100: all filled (clamped)"

# Decimal percent — truncated via ${percent%.*}
out=$(draw_bar "5h" "72.9")
assert_contains "$out" "72%"                    "draw_bar: decimal percent truncated"

# Malformed percent from an API must render as 0%, not crash or evaluate.
out=$(draw_bar "5h" "abc")
assert_eq "0%" "$(printf '%s\n' "$out" | awk '{ print $NF }')" "draw_bar: non-numeric percent renders as 0"

out=$(
  set -e
  draw_bar "5h" '$(id)' >/dev/null
  printf "OK\n"
)
assert_contains "$out" "OK"                     "draw_bar: strict-mode survives expression-like input"

# Optional notes stay on the bar line.
out=$(draw_bar "Weekly" 30 "3 resets")
assert_contains "$out" "· 3 resets"             "draw_bar: shows an inline note"
assert_eq "1" "$(printf '%s\n' "$out" | awk 'END { print NR }')" "draw_bar: inline note adds no rows"

# ── draw_unavailable ──────────────────────────────────────

out=$(draw_unavailable "Weekly")
assert_contains "$out" "--%"                    "draw_unavailable: shows --%"
assert_contains "$out" "░░░░░░░░░░░░░░░░░░░░"  "draw_unavailable: full empty bar"

out=$(draw_unavailable "Usage" "0 resets")
assert_contains "$out" "· 0 resets"             "draw_unavailable: shows an inline note"

# ── draw_banked_resets ───────────────────────────────────

out=$(DIM= RESET= draw_banked_resets "1" "10")
assert_eq "banked: 1 reset" "$(printf '%s\n' "$out" | sed 's/^[[:space:]]*//')" "draw_banked_resets: uses the singular label"

out=$(draw_banked_resets "2" "10" "1893456000")
assert_contains "$out" "banked: 2 resets"       "draw_banked_resets: keeps count with partial expiry data"
assert_contains "$out" "banked(1):"             "draw_banked_resets: shows known expiry with partial data"

out=$(draw_banked_resets "invalid" "10")
assert_eq "" "$out"                              "draw_banked_resets: omits invalid inventory data"

assert_eq "6" "$(banked_detail_label_width 0)"     "banked detail width: uses reset label without expiries"
assert_eq "11" "$(banked_detail_label_width 12)"  "banked detail width: grows for multiple index digits"

# ── draw_http_error ───────────────────────────────────────

out=$(draw_http_error "401" "session expired")
assert_contains "$out" "session expired"        "draw_http_error 401: shows expired_msg"
assert_contains "$out" "error:"                 "draw_http_error 401: shows error prefix"

out=$(draw_http_error "000" "ignored_msg")
assert_contains "$out" "network error"          "draw_http_error 000: network error message"

out=$(draw_http_error "500" "ignored_msg")
assert_contains "$out" "HTTP 500"               "draw_http_error 500: shows HTTP status code"

# ── wait_and_render_fetches ───────────────────────────────

out=$(
  set -e
  tmp_done=$(mktemp)
  printf 'done line\n' >"$tmp_done"
  tmp_pending=$(mktemp)
  ( exit 0 ) & pending_pid=$!
  WAIT_LABELS=("Done" "Pending")
  WAIT_TMPS=("$tmp_done" "$tmp_pending")
  WAIT_PIDS=("$pending_pid")
  wait_and_render_fetches
  printf "COMPLETED\n"
  printf "PIDS_LEFT=%d\n" "${#WAIT_PIDS[@]}"
  rm -f "$tmp_done" "$tmp_pending"
)
assert_contains "$out" "COMPLETED"   "wait loop: completes under set -e"
assert_contains "$out" "done line"   "wait loop: renders worker output"
assert_contains "$out" "PIDS_LEFT=0" "wait loop: reaped PIDs dropped after wait"

# A worker that renders output and then crashes must not look successful.
out=$(
  set -e
  tmp=$(mktemp)
  ( echo "5h ██ 42%"; exit 3 ) >"$tmp" & pid=$!
  WAIT_LABELS=("Partial")
  WAIT_TMPS=("$tmp")
  WAIT_PIDS=("$pid")
  wait_and_render_fetches
  rm -f "$tmp"
)
assert_contains "$out" "42%"                 "wait loop: partial worker keeps its output"
assert_contains "$out" "provider check failed" "wait loop: partial worker flagged as failed"

# Full fetch lifecycle under strict mode: cleanup after the wait loop must
# tolerate the emptied PID list (empty array expansion errors on bash < 4.4).
out=$(
  set -eu
  tmp=$(mktemp)
  ( exit 0 ) & pid=$!
  WAIT_LABELS=("Tidy")
  WAIT_TMPS=("$tmp")
  WAIT_PIDS=("$pid")
  wait_and_render_fetches
  cleanup_running_fetches
  printf "CLEAN\n"
)
assert_contains "$out" "CLEAN" "wait loop: cleanup survives emptied PID list under set -u"

# Redirected output must carry no ANSI escapes, including terminal-only
# control codes such as an erase-line prefix on rendered lines.
out=$(
  source "$AIUSAGE_SCRIPT"
  tmp_a=$(mktemp)
  tmp_b=$(mktemp)
  printf '  5h line\n' >"$tmp_a"
  ( exit 3 ) & pid=$!
  WAIT_LABELS=("First" "Second")
  WAIT_TMPS=("$tmp_a" "$tmp_b")
  WAIT_PIDS=("$pid")
  wait_and_render_fetches
  rm -f "$tmp_a" "$tmp_b"
)
assert_contains "$out" "Second" "redirected render: renders every section"
assert_not_contains "$out" $'\033' "redirected render: no ANSI escapes"
