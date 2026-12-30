#!/usr/bin/env bash
# Preserve the existing provider suite entry point. Isolate provider mocks in separate shells.
dir="$(cd "$(dirname "$0")" && pwd)" || exit 1

run_providers() {
  local file result=0
  for file in "$@"; do
    bash "$file" || {
      result=$?
      printf '%s exited with status %d\n' "${file##*/}" "$result" >&2
    }
  done
  return "$result"
}

files=("$dir"/providers/test_*.bash)
# Split after Antigravity so its timeout can overlap the remaining providers.
split=0
for file in "${files[@]}"; do
  split=$((split + 1))
  [[ "${file##*/}" == test_antigravity.bash ]] && break
done
if (( split == ${#files[@]} )); then
  run_providers "${files[@]}"
  exit $?
fi

# Keep both sides in the foreground process group for Ctrl-C. The pipe buffers
# later providers' output until the first group finishes, then cat drains it in order.
run_providers "${files[@]:split}" 2>&1 | (
  result=0
  run_providers "${files[@]:0:split}" </dev/null || result=$?
  cat || exit 1
  exit "$result"
)
statuses=("${PIPESTATUS[@]}")
# As in a serial run, the last provider failure determines the exit status.
if (( statuses[0] != 0 )); then
  exit "${statuses[0]}"
fi
exit "${statuses[1]}"
