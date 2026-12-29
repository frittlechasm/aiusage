#!/usr/bin/env bash
# Preserve the existing provider suite entry point. Isolate provider mocks in separate shells.
dir="$(cd "$(dirname "$0")" && pwd)" || exit 1
result=0
for file in "$dir"/providers/test_*.bash; do
  bash "$file" || {
    result=$?
    printf '%s exited with status %d\n' "${file##*/}" "$result" >&2
  }
done
exit "$result"
