#!/usr/bin/env bash
# Unit tests: installer command behavior.
# shellcheck source=../helpers/common.bash
source "$(dirname "$0")/../helpers/common.bash"

AIUSAGE_INSTALLER="$AIUSAGE_DIR/install.sh"
tmp_root=$(mktemp -d)
trap 'rm -rf "$tmp_root"; _test_summary' EXIT

deps_bin="$tmp_root/deps-bin"
mkdir -p "$deps_bin"
printf '#!/usr/bin/env sh\nexit 0\n' >"$deps_bin/jq"
printf '#!/usr/bin/env sh\nexit 0\n' >"$deps_bin/curl"
chmod 755 "$deps_bin/jq" "$deps_bin/curl"
test_path="$deps_bin:/usr/bin:/bin"

# PATH without curl or jq. Plain /bin is not enough: usrmerge distros link it to /usr/bin.
no_deps_path="$tmp_root/no-deps-path"
mkdir -p "$no_deps_path"
ln -s "$(command -v cat)" "$no_deps_path/cat"
ln -s "$(command -v uname)" "$no_deps_path/uname"

# ── no-argument install path & PATH profile update ────────

home_dir="$tmp_root/default-home"
mkdir -p "$home_dir"
default_dir="$home_dir/.local/bin"

env HOME="$home_dir" SHELL="/bin/bash" PATH="$test_path" AIUSAGE_INSTALL_SOURCE="$AIUSAGE_SCRIPT" \
  sh "$AIUSAGE_INSTALLER" >/dev/null 2>&1
assert_eq "0" "$?" "install default: exits 0"

out=$(env HOME="$home_dir" PATH="$test_path" "$default_dir/aiusage" --help 2>&1)
assert_eq "0" "$?" "install default: installed help exits 0"
assert_contains "$out" "Usage: aiusage" "install default: installed CLI prints usage"
assert_contains "$(cat "$home_dir/.bashrc")" "export PATH='$default_dir':\"\$PATH\"" "install: writes PATH export"

out=$(env HOME="$home_dir" SHELL="/bin/bash" PATH="$test_path" \
  sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" --dir "$default_dir" 2>&1)
assert_contains "$out" "already updates PATH" "install: repeated update is idempotent"

# Recognize safe profile lines written by older installers during an upgrade.
printf 'export PATH="%s:$PATH"\n' "$default_dir" > "$home_dir/.bashrc"
env HOME="$home_dir" SHELL="/bin/bash" PATH="$test_path" \
  sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" --dir "$default_dir" >/dev/null 2>&1
assert_eq "0" "$?" "install legacy profile: succeeds"
assert_eq "1" "$(wc -l < "$home_dir/.bashrc" | tr -d ' ')" "install legacy profile: no duplicate block"

# ── explicit install dir without PATH update ──────────────

install_dir="$tmp_root/bin"
out=$(env PATH="$test_path" sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" --dir "$install_dir" --no-path-update 2>&1)
assert_contains "$out" "add $install_dir to PATH" "install explicit: reports PATH hint with --no-path-update"

# ── zsh profile update ────────────────────────────────────

zsh_home="$tmp_root/zsh-home"
mkdir -p "$zsh_home"
zsh_dir="$tmp_root/zsh-bin"

env HOME="$zsh_home" SHELL="/bin/zsh" PATH="$test_path" \
  sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" --dir "$zsh_dir" >/dev/null 2>&1
assert_contains "$(cat "$zsh_home/.zshrc")" "export PATH='$zsh_dir':\"\$PATH\"" "install zsh: writes .zshrc"
assert_contains "$(cat "$zsh_home/.zprofile")" "export PATH='$zsh_dir':\"\$PATH\"" "install zsh: writes .zprofile"

# ── invalid inputs ────────────────────────────────────────

# Source only disposable profiles. Shell syntax in directory names stays data.
literal_dir="$tmp_root/"'bin-$(touch profile-proof)-`touch backtick-proof`-"-\-space '\''quote'
literal_home="$tmp_root/literal-home"
mkdir -p "$literal_home"
env HOME="$literal_home" SHELL="/bin/bash" PATH="$test_path" \
  sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" --dir "$literal_dir" >/dev/null 2>&1
actual=$(cd "$tmp_root" && env PATH="$test_path" sh -c '. "$1"; printf "%s" "$PATH"' test "$literal_home/.bashrc")
assert_eq "$literal_dir:$test_path" "$actual" "install literal path: exact PATH in sh"
assert_exit_1 "install literal path: no command substitution" test -e "$tmp_root/profile-proof"
assert_exit_1 "install literal path: no backtick substitution" test -e "$tmp_root/backtick-proof"

control_dir="$tmp_root/"$'carriage\rreturn'
env HOME="$literal_home" PATH="$test_path" sh "$AIUSAGE_INSTALLER" \
  --source "$AIUSAGE_SCRIPT" --dir "$control_dir" >/dev/null 2>&1
assert_eq "1" "$?" "install control path: rejects carriage return"
assert_exit_1 "install control path: no directory created" test -e "$control_dir"

trailing_dir="$tmp_root/"$'trailing\n'
env HOME="$literal_home" PATH="$test_path" AIUSAGE_INSTALL_DIR="$trailing_dir" \
  sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" >/dev/null 2>&1
assert_eq "1" "$?" "install environment path: rejects trailing newline"
assert_exit_1 "install environment path: no directory created" test -e "$tmp_root/trailing" -o -e "$trailing_dir"

env PATH="$test_path" sh "$AIUSAGE_INSTALLER" --source "$tmp_root/missing" --dir "$tmp_root/missing-bin" >/dev/null 2>&1
assert_eq "1" "$?" "install: missing source exits 1"

out=$(env PATH="$no_deps_path" /bin/sh "$AIUSAGE_INSTALLER" --source "$AIUSAGE_SCRIPT" --dir "$tmp_root/no-deps-bin" 2>&1)
code=$?
assert_eq "1" "$code" "install: missing deps exits 1"
assert_contains "$out" "missing required dependencies" "install: missing deps reports dependency error"
