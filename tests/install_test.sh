#!/usr/bin/env bash
# Smoke tests for install.sh and the shipped aliases.
# Pure bash on purpose: no bats/shunit2 to install, runs anywhere git does.
# Usage: bash tests/install_test.sh
set -u

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FAILED=0

fail() { echo "not ok - $1" >&2; FAILED=1; }
pass() { echo "ok - $1"; }
check() { # check <description> <actual> <expected>
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi
}

# Isolated HOME per case so the real ~/.gitconfig is never touched.
fresh_home() { local h="$TMP/$1"; mkdir -p "$h"; echo "$h"; }

# 1. include method (run from the repo root, option 1)
H=$(fresh_home include)
out=$(cd "$REPO_DIR" && printf '1\n' | HOME="$H" bash install.sh 2>&1)
check "include: exit code" "$?" "0"
check "include: include.path" \
    "$(HOME="$H" git config --global --get-all include.path)" \
    "$REPO_DIR/git-aliases.config"
check "include: alias.st resolved" \
    "$(cd "$TMP" && HOME="$H" git config --get alias.st)" "status -s"

# 2. inject method (run outside the repo => no local config, option 1)
H=$(fresh_home inject)
out=$(cd "$TMP" && printf '1\n' | HOME="$H" bash "$REPO_DIR/install.sh" 2>&1)
check "inject: exit code" "$?" "0"
check "inject: alias.st" "$(HOME="$H" git config --global --get alias.st)" "status -s"
check "inject: alias.hr" "$(HOME="$H" git config --global --get alias.hr)" 'reset --hard "@{u}"'
check "inject: alias count" \
    "$(HOME="$H" git config --global --get-regexp '^alias\.' | wc -l | tr -d ' ')" "14"

# 3. abort (option 2 outside the repo)
H=$(fresh_home abort)
if out=$(cd "$TMP" && printf '2\n' | HOME="$H" bash "$REPO_DIR/install.sh" 2>&1); then
    fail "abort: exit code was 0"
else
    pass "abort: exits non-zero"
fi
check "abort: message" "$(printf '%s' "$out" | grep -c 'aborted')" "1"
check "abort: no aliases written" \
    "$(HOME="$H" git config --global --get-regexp '^alias\.' 2>/dev/null)" ""

# 4. aliases actually work in a scratch repo (same HOME => global config is used)
H=$(fresh_home usage)
(cd "$TMP" && printf '1\n' | HOME="$H" bash "$REPO_DIR/install.sh" >/dev/null 2>&1)
W="$TMP/work"; mkdir -p "$W"; cd "$W" || exit 1
export HOME="$H" GIT_CONFIG_GLOBAL="$H/.gitconfig"
git init -q -b master . && git config user.email t@example.com && git config user.name T
echo hi > f && git add f
git co -q -m init
check "alias co: commit created" "$(git rev-parse --verify HEAD >/dev/null 2>&1 && echo yes)" "yes"
echo more >> f
check "alias st: shows modified file" "$(git st | grep -c '^ M f')" "1"
check "alias di: shows diff" "$(git di | grep -c '^+more')" "1"
git add f && git co -q -m second
if git ll | grep -q 'f$'; then pass "alias ll: lists file stats"; else fail "alias ll failed"; fi
check "alias hist: logs subject" "$(git hist | grep -c 'second')" "1"
if git tree | grep -q 'second'; then pass "alias tree: renders graph"; else fail "alias tree failed"; fi
git undo -q
check "alias undo: HEAD back to init" "$(git log -1 --pretty=%s)" "init"
git ch -q -b other
check "alias ch/br: branch created and listed" "$(git br | grep -c 'other')" "1"
if git sh --stat -q HEAD >/dev/null 2>&1; then pass "alias sh: shows commit"; else fail "alias sh failed"; fi

# 5. hr (reset --hard @{u}) against a bare remote
git ch -q master
git init -q --bare "$TMP/remote.git"
git remote add origin "$TMP/remote.git"
git ps -q -u origin master >/dev/null 2>&1
echo local >> f && git add f && git co -q -m local
git hr -q
check "alias hr: reset to upstream" "$(git log -1 --pretty=%s)" "init"

echo
if [ "$FAILED" -eq 0 ]; then
    echo "all tests passed"
else
    echo "some tests FAILED"
    exit 1
fi
