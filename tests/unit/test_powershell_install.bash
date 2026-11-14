#!/usr/bin/env bash
source "$(dirname "$0")/../helpers/common.bash"
if ! command -v pwsh >/dev/null 2>&1; then
  skip "PowerShell wrapper: literal path and argument forwarding" "pwsh unavailable"
  exit 0
fi
tmp_root=$(mktemp -d)
trap 'rm -rf "$tmp_root"; _test_summary' EXIT
pwsh -NoLogo -NoProfile -NonInteractive -File "$AIUSAGE_DIR/tests/helpers/powershell_install.ps1" \
  "$AIUSAGE_DIR/install.ps1" "$tmp_root" >/dev/null 2>&1
assert_eq 0 "$?" "PowerShell wrapper: literal path, forwarded arguments, and exit status"
exit "$((_FAIL > 0))"
