#!/bin/sh
# platform: host-agnostic
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d "${TMPDIR:-/tmp}/pip-wrapper-test.XXXXXX")"
trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL $*"; exit 1; }

p="$t/prefix"; mkdir -p "$p/bin" "$t/stub"
cat > "$p/bin/python3.15" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$t/py.log"
printf '%s\n' "\$PIP_DISABLE_PIP_VERSION_CHECK" > "$t/env"
exit \${PYRC:-0}
EOF
cat > "$t/helper" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$t/helper.log"
EOF
cat > "$t/stub/id" <<EOF
#!/bin/sh
echo "\${FAKE_UID:-501}"
EOF
chmod 755 "$p/bin/python3.15" "$t/helper" "$t/stub/id"
MAVERGREEN_HELPER="$t/helper" sh "$here/../build/pip-wrapper.sh" "$p" python315 > "$t/pip"
chmod 755 "$t/pip"
run() { rm -f "$t/py.log" "$t/helper.log"; PATH="$t/stub:/usr/bin:/bin" "$t/pip" "$@" > "$t/out" 2>&1; }

run --version || fail "pip --version failed: $(cat "$t/out")"
[ "$(cat "$t/py.log")" = "-m pip --version" ] || fail "pip --version ran: $(cat "$t/py.log")"
[ "$(cat "$t/env")" = 1 ] || fail "PIP_DISABLE_PIP_VERSION_CHECK is not 1"
run install requests || fail "a non-root install failed"
[ ! -f "$t/helper.log" ] || fail "a non-root install relinked: $(cat "$t/helper.log")"
run install -U pip || fail "a non-root pip upgrade (pip's own user-install fallback) was refused: $(cat "$t/out")"

FAKE_UID=0; export FAKE_UID
for args in "install -U pip" "install --upgrade pip" "install pip==26.0" "install requests Pip" "install pip[x]>=1" "uninstall -y pip"; do
  # shellcheck disable=SC2086
  if run $args; then fail "root 'pip $args' was not refused"; fi
  [ ! -f "$t/py.log" ] || fail "root 'pip $args' still ran pip"
  grep -q 'pip updates with the python315 pkg' "$t/out" || fail "root 'pip $args' said: $(cat "$t/out")"
done
run install --user -U pip || fail "root 'pip install --user -U pip' was refused"
[ ! -f "$t/helper.log" ] || fail "a --user install relinked"
run install -r pip requests || fail "a requirements file named pip was taken for pip itself"
[ "$(cat "$t/helper.log")" = "link python315
unlink python315
link python315" ] || fail "a root install relinked: $(cat "$t/helper.log" 2>/dev/null)"
PYRC=3; export PYRC; run uninstall -y requests && fail "a failing root uninstall exited 0"; unset PYRC
grep -q . "$t/helper.log" || fail "a failing root uninstall did not relink"
run list || fail "root pip list failed"
[ ! -f "$t/helper.log" ] || fail "root pip list relinked"
echo "PASS: pip wrapper runs python3.15 -m pip without its version check, refuses pip installing, upgrading or uninstalling itself as root, relinks after a root install or uninstall, and leaves user installs alone"
