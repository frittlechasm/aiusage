#!/usr/bin/env bash
# Mock credential commands; native help can check quoting without Keychain access.
source "$(dirname "$0")/../helpers/common.bash"
if ! command -v python3 >/dev/null 2>&1; then
  skip "Keychain write transport" "requires python3 to check stdin arguments"
  exit 0
fi
tmp_root=$(mktemp -d)
trap 'rm -rf "$tmp_root"; _test_summary' EXIT

security() {
  [[ "$#" == 1 && "$1" == -i ]] || return 98
  : > "$tmp_root/called"
  python3 -c '
import os, pathlib, shlex, subprocess, sys
command = sys.stdin.read()
expected = pathlib.Path(os.environ["FIXTURE_PATH"]).read_text()
args = shlex.split(command)
valid = (command.count("\n") == 1 and len(command.encode()) <= 4095 and
         args == ["add-generic-password", "-U", "-s", "fixture-service", "-a", "fixture-user", "-w", expected])
if valid and sys.platform == "darwin":
    # Exercise the actual Apple tokenizer using only its static help command.
    literal = command.split(" \"-w\" ", 1)[1]
    result = subprocess.run(["/usr/bin/security", "-q", "-i"],
                            input=("help " + literal).encode(), capture_output=True)
    valid = result.returncode == 1 and ("no such command: " + expected + "\n").encode() in result.stderr
sys.exit(0 if valid else 97)
' || return 97
  return "${security_status:-0}"
}

# Quotes, backslashes, whitespace and Unicode stay inside one stdin argument.
fixture=$'fixture-"-\\-space-\t-\047-✓'
(umask 077; printf '%s' "$fixture" > "$tmp_root/value")
export FIXTURE_PATH="$tmp_root/value"
(
  set -euo pipefail
  USER=fixture-user macos_keychain_write fixture-service "$fixture"
)
assert_eq 0 "$?" "Keychain write: exact stdin value under strict mode, no value in argv"
assert_exit_0 "Keychain write: invokes security" test -e "$tmp_root/called"

security_status=7
USER=fixture-user macos_keychain_write fixture-service "$fixture"
assert_eq 7 "$?" "Keychain write: propagates security failure"
unset security_status

for invalid in $'fixture\nsecond-line' $'fixture\rsecond-line'; do
  rm -f "$tmp_root/called"
  USER=fixture-user macos_keychain_write fixture-service "$invalid"
  assert_eq 1 "$?" "Keychain write: rejects multiline commands"
  assert_exit_1 "Keychain write: no invocation for multiline input" test -e "$tmp_root/called"
done
# A multibyte value must be counted in bytes, including the serialized options.
utf8_locale=$(locale -a 2>/dev/null | LC_ALL=C grep -Ei '^(C|en_US)\.(UTF-?8|utf8)$' | head -n 1)
if [[ -n "$utf8_locale" ]]; then
  for boundary in 4094 4095; do
    fixture=$(python3 - "$boundary" <<'PY'
import sys
prefix = 'add-generic-password -U "-s" "fixture-service" "-a" "fixture-user" "-w" ""'
budget = int(sys.argv[1]) - len(prefix.encode())
print('✓' * (budget // 3) + 'a' * (budget % 3), end='')
PY
)
    printf '%s' "$fixture" > "$tmp_root/value"
    rm -f "$tmp_root/called"
    (
      # Bash 3.2 needs a standalone assignment to activate this locale.
      LC_ALL="$utf8_locale"
      USER=fixture-user macos_keychain_write fixture-service "$fixture"
    )
    status=$?
    if [[ "$boundary" == 4094 ]]; then
      assert_eq 0 "$status" "Keychain write: 4094-byte multibyte command succeeds"
      assert_exit_0 "Keychain write: boundary command reaches security" test -e "$tmp_root/called"
    else
      assert_eq 1 "$status" "Keychain write: 4095-byte multibyte command rejected"
      assert_exit_1 "Keychain write: oversized boundary never reaches security" test -e "$tmp_root/called"
    fi
  done
else
  skip "Keychain byte boundaries" "requires a UTF-8 locale"
fi

fixture=fixture-large
for ((i = 0; i < 9; i++)); do fixture="$fixture$fixture"; done
rm -f "$tmp_root/called"
USER=fixture-user macos_keychain_write fixture-service "$fixture"
assert_eq 1 "$?" "Keychain write: rejects oversized command before invocation"
assert_exit_1 "Keychain write: no invocation for oversized input" test -e "$tmp_root/called"
(
  set -euo pipefail
  OSTYPE=darwin _cursor_cache_write "$fixture"
  OSTYPE=darwin _copilot_cache_write "$fixture"
)
assert_eq 0 "$?" "Keychain write: skipped cache writes stay isolated under strict mode"
exit "$((_FAIL > 0))"
