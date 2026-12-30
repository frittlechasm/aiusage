#!/usr/bin/env bash
# Exercise the real runner without recursively invoking this suite.
source "$(dirname "$0")/../helpers/common.bash"

root=$(mktemp -d) || exit 1
trap 'rm -rf "$root"; _test_summary' EXIT
runner="$root/run_tests"
cp "$AIUSAGE_DIR/tests/run_tests" "$runner" || exit 1
mkdir "$root/unit" "$root/integration" || exit 1
# Neither group can finish until its peer starts. Integration prints first.
cat >"$root/unit/test_example.bash" <<'UNIT'
touch "$0.started"
for i in {1..200}; do
  if [[ -f "${0%/*}/../integration/test_example.bash.started" ]]; then
    echo PASS unit
    exit 0
  fi
  sleep 0.01
done
exit 90
UNIT
cat >"$root/integration/test_example.bash" <<'INTEGRATION'
for i in {1..200}; do
  if [[ -f "${0%/*}/../unit/test_example.bash.started" ]]; then
    echo PASS integration
    echo diagnostic >&2
    touch "$0.started"
    exit 0
  fi
  sleep 0.01
done
exit 91
INTEGRATION
out=$("$runner" 2>&1)
assert_eq 0 "$?" "runner: unit and integration tests overlap"
assert_contains "$out" "Results: 2 passed, 0 failed" "runner: counts both groups exactly once"
if [[ "$out" == *"PASS unit"*"PASS integration"$'\n'"diagnostic"* ]]; then
  pass "runner: reports units before integration output and diagnostics"
else
  fail "runner: reports units before integration output and diagnostics" "unexpected order"
fi

# Signal the runner alone while both groups are active. A surviving loop would start test_example.
printf 'touch "$0.ready"\nsleep 2\n' >"$root/integration/test_cancel.bash"
cat >"$root/unit/test_cancel.bash" <<'UNIT'
for i in {1..200}; do
  if [[ -f "${0%/*}/../integration/test_cancel.bash.ready" ]]; then
    kill -s "$signal" "$runner_pid" || exit 1
    sleep 2
    exit 0
  fi
  sleep 0.01
done
exit 90
UNIT
for group in unit integration; do
  printf 'touch "$0.later"\n' >"$root/$group/test_example.bash"
done
for signal in HUP INT TERM; do
  # A noninteractive shell can start background jobs with SIGINT ignored.
  if ! bash -c 'trap "exit 0" "$1"; kill -s "$1" "$$"; exit 1' _ "$signal"; then
    skip "runner: SIG$signal cancellation" "signal ignored by the caller"
    continue
  fi
  rm -f "$root/integration/test_cancel.bash.ready" "$root"/{unit,integration}/test_example.bash.later
  out=$(signal="$signal" bash -c 'export runner_pid=$$; exec "$1"' _ "$runner" 2>&1)
  status=$?
  case "$signal" in
    HUP) expected=129 ;;
    INT) expected=130 ;;
    TERM) expected=143 ;;
  esac
  assert_eq "$expected" "$status" "runner: stops on SIG$signal sent to its PID"
  assert_not_contains "$out" "Results:" "runner: no summary after SIG$signal"
  for group in unit integration; do
    assert_exit_1 "runner: no later $group file after SIG$signal" test -f "$root/$group/test_example.bash.later"
  done
done
rm "$root"/{unit,integration}/test_cancel.bash

# Deliver TERM after the fork but before the runner records the worker PID.
cat >"$root/startup.bash" <<'STARTUP'
unset BASH_ENV
trap 'if [[ "$BASH_COMMAND" == "worker=\$!" ]]; then
  kill -TERM "$$"
fi' DEBUG
STARTUP
printf 'sleep 0.1\ntouch "$0.finished"\n' >"$root/unit/test_example.bash"
out=$(BASH_ENV="$root/startup.bash" "$runner" 2>&1)
assert_eq 143 "$?" "runner: handles TERM during worker registration"
assert_not_contains "$out" "Results:" "runner: no summary after startup cancellation"
assert_exit_1 "runner: startup cancellation stops the suite" test -f "$root/unit/test_example.bash.finished"

printf 'exit 11\n' >"$root/unit/test_example.bash"
printf 'exit 12\n' >"$root/integration/test_example.bash"
out=$("$runner" 2>&1)
assert_eq 1 "$?" "runner: crashes in both groups fail the suite"
assert_contains "$out" "exited with status 11" "runner: reports the unit crash"
assert_contains "$out" "exited with status 12" "runner: reports the integration crash"
assert_contains "$out" "Results: 0 passed, 2 failed" "runner: counts both crashes exactly once"

printf 'echo PASS unit\necho SKIP optional\n' >"$root/unit/test_example.bash"
printf 'echo FAIL integration\n' >"$root/integration/test_example.bash"

out=$("$runner" unit/test_example.bash 2>&1)
assert_eq 0 "$?" "runner: selects the unit file by its exact path"
assert_contains "$out" "Results: 1 passed, 0 failed, 1 skipped" "runner: counts only selected tests"

out=$("$runner" integration/test_example.bash 2>&1)
assert_eq 1 "$?" "runner: reports a printed failure even when the file exits zero"
assert_contains "$out" "Results: 0 passed, 1 failed" "runner: distinguishes identical basenames"

out=$("$runner" 2>&1)
assert_eq 1 "$?" "runner: no arguments still runs both directories"
assert_contains "$out" "Results: 1 passed, 1 failed, 1 skipped" "runner: full suite combines results"

# A provider can run alone, through the provider suite or through the full suite.
providers="$root/integration/providers"
mkdir "$providers" || exit 1
cp "$AIUSAGE_DIR/tests/integration/test_providers.bash" "$root/integration/" || exit 1
printf 'echo PASS first\n' >"$providers/test_example.bash"
printf 'echo PASS second\n' >"$providers/test_later.bash"

out=$("$runner" integration/providers/test_example.bash 2>&1)
assert_eq 0 "$?" "runner: selects a nested provider by exact path"
assert_contains "$out" "Results: 1 passed, 0 failed" "runner: runs only the requested provider"
assert_contains "$out" "PASS first" "runner: selects the provider with the matching basename"

out=$("$runner" integration/providers/test_later.bash 2>&1)
assert_eq 0 "$?" "runner: selects a provider other than the first"
assert_contains "$out" "PASS second" "runner: runs the second provider"
assert_not_contains "$out" "PASS first" "runner: skips the first provider"

out=$("$runner" integration/test_providers.bash 2>&1)
assert_eq 0 "$?" "runner: keeps the combined provider command"
assert_contains "$out" "Results: 2 passed, 0 failed" "runner: includes all providers"

out=$("$runner" 2>&1)
assert_contains "$out" "Results: 3 passed, 1 failed, 1 skipped" "runner: counts each provider once in the full suite"

printf 'exit 19\n' >"$providers/test_example.bash"
out=$("$runner" integration/test_providers.bash 2>&1)
assert_eq 1 "$?" "runner: a later success cannot hide a provider crash"
assert_contains "$out" "PASS second" "runner: continues after a provider crash"
printf 'exit 23\n' >"$providers/test_later.bash"
out=$("$runner" integration/test_providers.bash 2>&1)
assert_eq 1 "$?" "runner: fails when both providers crash"
assert_contains "$out" "test_example.bash exited with status 19" "runner: identifies the first crash"
assert_contains "$out" "test_later.bash exited with status 23" "runner: identifies the second crash"

# Make each side wait for the other to start. The later file prints first.
printf 'echo PASS alpha\n' >"$providers/test_alpha.bash"
cat >"$providers/test_antigravity.bash" <<'PROVIDER'
touch "$0.started"
for i in {1..200}; do
  if [[ -f "${0%/*}/second.started" ]]; then
    echo PASS antigravity
    exit 0
  fi
  sleep 0.01
done
exit 90
PROVIDER
cat >"$providers/test_example.bash" <<'PROVIDER'
for i in {1..200}; do
  if [[ -f "${0%/*}/test_antigravity.bash.started" ]]; then
    echo PASS example
    echo diagnostic >&2
    touch "${0%/*}/second.started"
    exit 0
  fi
  sleep 0.01
done
exit 91
PROVIDER
printf 'echo SKIP optional\n' >"$providers/test_later.bash"
out=$("$runner" integration/test_providers.bash 2>&1)
assert_eq 0 "$?" "runner: Antigravity and the other providers overlap"
# Keep failure diagnostics on one line so the outer runner cannot count fixture output.
assert_contains "${out//$'\n'/|}" 'PASS alpha|PASS antigravity|PASS example|diagnostic|SKIP optional' \
  "runner: keeps provider output and diagnostics in file order"
assert_contains "$out" "Results: 3 passed, 0 failed, 1 skipped" "runner: counts both sides exactly once"
rm "$providers/test_alpha.bash"

printf 'exit 19\n' >"$providers/test_antigravity.bash"
printf 'echo PASS example\n' >"$providers/test_example.bash"
out=$("$runner" integration/test_providers.bash 2>&1)
assert_eq 1 "$?" "runner: parallel provider success cannot mask an Antigravity crash"
assert_contains "$out" "test_antigravity.bash exited with status 19" "runner: reports the Antigravity crash"

printf 'exit 23\n' >"$providers/test_example.bash"
out=$(bash "$root/integration/test_providers.bash" 2>&1)
assert_eq 23 "$?" "runner: keeps the last failing status in file order"
assert_contains "$out" "test_example.bash exited with status 23" "runner: reports the other provider crash"
assert_contains "$out" "SKIP optional" "runner: continues after concurrent failures"

printf 'echo PASS antigravity\n' >"$providers/test_antigravity.bash"
out=$("$runner" integration/test_providers.bash 2>&1)
assert_eq 1 "$?" "runner: Antigravity success cannot mask another provider crash"
assert_contains "$out" "Results: 1 passed, 1 failed, 1 skipped" "runner: counts a parallel crash once"

printf 'exit 17\n' >"$root/unit/test_example.bash"
out=$("$runner" unit/test_example.bash 2>&1)
assert_eq 1 "$?" "runner: nonzero script status fails a single-file run"
assert_contains "$out" "exited with status 17" "runner: reports the script status"

# A runner could execute a file and then reject the arguments without printing a summary.
for fixture in "$root"/{unit,integration}/test_example.bash "$providers"/test_*.bash; do
  printf 'touch %q\n' "$root/ran" >"$fixture" || exit 1
done

assert_rejected() {
  local out
  rm -f "$root/ran"
  out=$("$runner" "$@" 2>&1)
  assert_eq 2 "$?" "runner: rejects '$*'"
  assert_not_contains "$out" "Results:" "runner: no summary for '$*'"
  assert_exit_1 "runner: no tests run for '$*'" test -e "$root/ran"
}

for selector in '' 'unit/test_missing.bash' 'unit/test_*.bash' 'unit/../unit/test_example.bash'; do
  assert_rejected "$selector"
done
assert_rejected 'integration/providers/test_*.bash'
assert_rejected 'integration/providers/../test_example.bash'
assert_rejected unit/test_example.bash integration/test_example.bash
exit "$((_FAIL > 0))"
