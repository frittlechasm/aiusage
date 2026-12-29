#!/usr/bin/env bash
# Exercise the real runner without recursively invoking this suite.
source "$(dirname "$0")/../helpers/common.bash"

root=$(mktemp -d) || exit 1
trap 'rm -rf "$root"; _test_summary' EXIT
runner="$root/run_tests"
cp "$AIUSAGE_DIR/tests/run_tests" "$runner" || exit 1
mkdir "$root/unit" "$root/integration" || exit 1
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

printf 'exit 17\n' >"$root/unit/test_example.bash"
out=$("$runner" unit/test_example.bash 2>&1)
assert_eq 1 "$?" "runner: nonzero script status fails a single-file run"
assert_contains "$out" "exited with status 17" "runner: reports the script status"

# A runner could execute a file and then reject the arguments without printing a summary.
for fixture in "$root"/{unit,integration}/test_example.bash; do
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
assert_rejected unit/test_example.bash integration/test_example.bash
exit "$((_FAIL > 0))"
