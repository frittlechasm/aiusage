#!/usr/bin/env bash
source "$(dirname "$0")/../../helpers/common.bash" || exit 1

_agy_tmp=$(mktemp -d)
mkdir "$_agy_tmp/bin" "$_agy_tmp/home"
ln -s "$(command -v jq)" "$_agy_tmp/bin/jq"
printf '#!/bin/sh\nexit 1\n' >"$_agy_tmp/bin/curl"
printf '#!/bin/sh\nexit 1\n' >"$_agy_tmp/bin/security"
cat >"$_agy_tmp/bin/agy" <<'EOF'
#!/bin/sh
if [ "$AGY_TEST_HANG" = "$1" ]; then
  sleep 12 &
  child=$!
  printf '%s %s\n' "$$" "$child" >"$HOME/agy-pids"
  wait "$child"
  touch "$HOME/agy-hang-finished"
fi
if [ "$1" = --version ]; then
  printf '%s\n' "$AGY_TEST_VERSION"
  exit 0
fi
touch "$HOME/usage-requested"
[ "$*" = "-p /usage --output-format json" ] || exit 1
if [ "$AGY_TEST_FAIL" = 1 ]; then
  printf 'private sign-in diagnostics\n' >&2
  exit 1
fi
cat "$HOME/usage.json"
EOF
printf '#!/bin/sh\nexit 0\n' >"$_agy_tmp/bin/gemini"
chmod 755 "$_agy_tmp/bin/"{agy,gemini,curl,security}

antigravity_cli() {
  exec env -i PATH="${AGY_TEST_PATH:-$_agy_tmp/bin:/usr/bin:/bin}" HOME="$_agy_tmp/home" USER=aiusage-test TMPDIR="$_agy_tmp" TZ=UTC LC_ALL=C \
    AGY_TEST_VERSION="${AGY_TEST_VERSION:-1.1.11}" AGY_TEST_FAIL="${AGY_TEST_FAIL:-0}" AGY_TEST_HANG="${AGY_TEST_HANG:-}" \
    BASH_ENV="${AGY_TEST_STARTUP:+$_agy_tmp/startup.bash}" AGY_TEST_STARTUP="${AGY_TEST_STARTUP:-}" \
    /bin/bash "$AIUSAGE_SCRIPT" "$@" 2>&1
}

cat >"$_agy_tmp/home/usage.json" <<'EOF'
{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
  {"name":"Gemini Models","buckets":[
    {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2030-01-02T00:00:00Z"},
    {"id":"gemini-5h","window":"5h","remaining_fraction":0.2,"reset_time":"2030-01-03T00:00:00Z"}]},
  {"name":"Claude\u001b and GPT models","buckets":[
    {"id":"3p-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2030-01-04T00:00:00Z\nInvented\u001fweekly\u001f50\u001f"},
    {"id":"3p-5h","window":"5h","remaining_fraction":1,"disabled":true},
    {"id":"3p-5h-invalid","window":"5h","remaining_fraction":1,"disabled":"true"}]},
  {"name":"Missing quota","buckets":[{"window":"weekly"}]},
  {"name":"Invalid quota","buckets":[{"window":"weekly","remaining_fraction":1.5}]}
]}}}
EOF
out=$(antigravity_cli)
assert_contains "$out" "Gemini Models" "Antigravity: renders model group"
assert_contains "$out" "Claude and GPT models" "Antigravity: renders third-party model group"
assert_not_contains $'\n'"$out"$'\n' $'\nGemini\n' "default discovery: skips installed Gemini CLI"
weekly=$(printf '%s\n' "$out" | awk '$1 == "Weekly" {print; getline; print; exit}')
five_hour=$(printf '%s\n' "$out" | awk '$1 == "5h" {print; getline; print; exit}')
assert_contains "$weekly" "25%" "Antigravity: converts remaining fraction to used percent"
assert_contains "$out" "100%" "Antigravity: exhausted quota renders as fully used"
assert_contains "$weekly" "Jan 02 12:00AM" "Antigravity: renders the weekly reset"
assert_contains "$five_hour" "80%" "Antigravity: renders five-hour usage"
assert_contains "$five_hour" "Jan 03 12:00AM" "Antigravity: renders the five-hour reset"
assert_not_contains "$out" "Missing quota" "Antigravity: skips missing fractions"
assert_not_contains "$out" "Invalid quota" "Antigravity: skips invalid fractions"
assert_not_contains "$out" "Invented" "Antigravity: rejects a reset that could be read as another quota row"
assert_eq "1" "$(printf '%s\n' "$out" | awk '$1 == "5h" {n++} END {print n+0}')" "Antigravity: skips disabled or invalid buckets"
assert_not_contains "$out" $'\033' "Antigravity: redirected output is escape-free"

out=$(antigravity_cli all)
assert_contains "$out" "Gemini Models" "all: renders Antigravity under strict mode"

out=$(antigravity_cli all gemini antigravity)
assert_contains "$out" $'\nGemini\n' "all gemini: includes explicitly requested Gemini"
assert_eq "1" "$(printf '%s\n' "$out" | awk '/^Antigravity$/ {n++} END {print n+0}')" "all antigravity: renders the provider once"

rm -f "$_agy_tmp/home/usage-requested"
out=$(AGY_TEST_VERSION=1.1.10 antigravity_cli antigravity)
assert_contains "$out" "requires agy 1.1.11" "Antigravity: rejects older print mode"
assert_exit_1 "Antigravity: older print mode never receives /usage" test -e "$_agy_tmp/home/usage-requested"

mkdir -p "$_agy_tmp/home/.gemini/antigravity-cli"
printf '%s\n' '{"disableSlashCommands":true}' >"$_agy_tmp/home/.gemini/antigravity-cli/settings.json"
out=$(antigravity_cli antigravity)
assert_contains "$out" "require slash commands to be enabled" "Antigravity: explains why print mode is disabled"
assert_exit_1 "Antigravity: /usage is never sent as a model prompt" test -e "$_agy_tmp/home/usage-requested"
rm -f "$_agy_tmp/home/.gemini/antigravity-cli/settings.json"

out=$(AGY_TEST_FAIL=1 antigravity_cli antigravity gemini)
assert_contains "$out" "Antigravity quota check failed" "Antigravity: handles a failed CLI"
assert_not_contains "$out" "private sign-in diagnostics" "Antigravity: keeps upstream stderr out of the report"
assert_contains "$out" "not logged in run: gemini" "Antigravity: a failed CLI preserves other provider output"

out=$(AGY_TEST_HANG=--version antigravity_cli antigravity gemini)
assert_contains "$out" "Antigravity version check timed out" "Antigravity: bounds a stalled version check"
assert_contains "$out" "not logged in run: gemini" "Antigravity: a stalled version check preserves peer output"
assert_exit_1 "Antigravity: deadline stops the stalled version check" test -e "$_agy_tmp/home/agy-hang-finished"

rm -f "$_agy_tmp/home/agy-pids" "$_agy_tmp/home/agy-hang-finished"
AGY_TEST_HANG=-p antigravity_cli antigravity >"$_agy_tmp/cancel-output" &
cli_pid=$!
deadline=$((SECONDS + 5))
while [[ ! -s "$_agy_tmp/home/agy-pids" ]] && ((SECONDS < deadline)); do
  sleep 0.05
done
if read -r agy_pid agy_child <"$_agy_tmp/home/agy-pids" && kill -TERM "$cli_pid"; then
  wait "$cli_pid" 2>/dev/null; code=$?
  assert_eq "143" "$code" "Antigravity: CLI exits with SIGTERM during the probe"
  assert_exit_1 "Antigravity: cancellation interrupts the stalled probe" test -e "$_agy_tmp/home/agy-hang-finished"
  assert_exit_1 "Antigravity: cancellation stops and reaps the probe" kill -0 "$agy_pid"
  if command -v ps >/dev/null; then
    child_state=$(ps -o stat= -p "$agy_child")
    [[ -z "$child_state" || "$child_state" == *Z* ]] &&
      pass "Antigravity: cancellation stops the probe's child" ||
      fail "Antigravity: cancellation stops the probe's child" "child state $child_state"
  else
    skip "Antigravity: cancellation stops the probe's child" "ps unavailable"
  fi
  assert_exit_1 "Antigravity: cancellation cleans up before CLI exit" compgen -G "$_agy_tmp/aiusage-antigravity.*"
else
  fail "Antigravity: cancel a running probe" "the probe did not start"
  wait "$cli_pid" 2>/dev/null
fi

cat >"$_agy_tmp/startup.bash" <<'EOF'
# Inject TERM immediately before each resource is recorded.
set -T
trap 'case "$AGY_TEST_STARTUP:$BASH_COMMAND" in
  '\''file:WAIT_TMPS+=("$tmp")'\'')
    printf "%s\n" "$tmp" >"$HOME/startup-resource"
    kill -TERM "$$"
    ;;
  '\''worker:WAIT_PIDS+=("$!")'\'')
    printf "%s\n" "$!" >"$HOME/startup-resource"
    kill -TERM "$$"
    ;;
esac' DEBUG
EOF
for boundary in file worker; do
  rm -f "$_agy_tmp/home/startup-resource"
  AGY_TEST_STARTUP="$boundary" AGY_TEST_HANG=-p antigravity_cli antigravity >/dev/null 2>&1 &
  wait "$!" 2>/dev/null; code=$?
  assert_eq 143 "$code" "provider launch: re-raises TERM during $boundary registration"
  if read -r resource <"$_agy_tmp/home/startup-resource"; then
    if [[ "$boundary" == file ]]; then
      assert_exit_1 "provider launch: removes the newly created output file" test -e "$resource"
    else
      assert_exit_1 "provider launch: reaps the newly spawned worker" kill -0 "$resource"
    fi
  else
    fail "provider launch: inject TERM during $boundary registration" "boundary was not reached"
  fi
done

for helper in awk cat chmod date mktemp rm sed sleep touch; do
  ln -s "$(command -v "$helper")" "$_agy_tmp/bin/$helper"
done
out=$(cd "$_agy_tmp" && AGY_TEST_PATH=bin antigravity_cli antigravity)
assert_contains "$out" "Gemini Models" "Antigravity: resolves commands on a relative-only PATH"

printf '%s\n' '{"status":"SUCCESS","response":"looks like usage"}' >"$_agy_tmp/home/usage.json"
out=$(antigravity_cli antigravity)
assert_contains "$out" "quota data is unavailable" "Antigravity: requires a structured usage report"

rm -f "$_agy_tmp/bin/agy"
out=$(antigravity_cli antigravity); code=$?
assert_eq "1" "$code" "Antigravity: missing optional CLI exits 1"
assert_contains "$out" "agy is not installed" "Antigravity: reports missing CLI"
rm -rf "$_agy_tmp"
