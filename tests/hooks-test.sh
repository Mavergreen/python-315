#!/bin/sh
# platform: host-agnostic
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d "${TMPDIR:-/tmp}/hooks-test.XXXXXX")"
trap 'chmod -R u+w "$t" 2>/dev/null; rm -rf "$t"' EXIT
fail() { echo "FAIL $*"; exit 1; }

prefix=/usr/local/mavergreen/python315
vol="$t/vol"; tree="$vol$prefix"; sp="$tree/lib/python3.15/site-packages"
stash="$vol/usr/local/mavergreen/var/python315/pip-globals"
for k in preinstall postinstall; do
  { printf 'ROOT="%s"\n' "$vol"; sh "$here/../build/hooks.sh" "$k" "$prefix" python315; } > "$t/$k"
done
mkdir -p "$vol/usr/local/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/link.log"\n' "$t" > "$vol/usr/local/bin/mavergreen"
chmod 755 "$vol/usr/local/bin/mavergreen"

stage() {
  rm -rf "$tree"; mkdir -p "$sp/pip" "$sp/pip-$1.dist-info" "$tree/bin"
  : > "$sp/_mavergreen_family.py"; echo "pip $1" > "$sp/pip/__init__.py"
  printf '#!/bin/sh\n' > "$tree/bin/pip"; ln -s python3.15 "$tree/bin/python3"; : > "$tree/bin/python3.15"
  ( cd "$tree" && find lib/python3.15/site-packages bin -mindepth 1 -maxdepth 1 ) | sort > "$t/list"
  mv "$t/list" "$tree/lib/python3.15/mavergreen-shipped.txt"
}

sh "$t/preinstall" || fail "preinstall with no tree failed"
stage 26.1
mkdir -p "$sp/requests" "$sp/requests-2.32.dist-info"; echo user > "$sp/requests/__init__.py"
printf '#!/bin/sh\n' > "$tree/bin/normalizer"; : > "$sp/.hidden.pth"
sh "$t/preinstall" || fail "preinstall failed"
for e in lib/python3.15/site-packages/requests lib/python3.15/site-packages/requests-2.32.dist-info \
    lib/python3.15/site-packages/.hidden.pth bin/normalizer; do
  [ -e "$stash/$e" ] || fail "preinstall did not stash $e"
  [ ! -e "$tree/$e" ] || fail "preinstall left $e in the tree"
done
for e in lib/python3.15/site-packages/pip bin/pip bin/python3; do
  [ ! -e "$stash/$e" ] && [ ! -L "$stash/$e" ] || fail "preinstall stashed shipped $e"
done

stage 26.2
sh "$t/postinstall" || fail "postinstall failed"
[ "$(cat "$sp/requests/__init__.py")" = user ] || fail "postinstall did not restore requests"
[ -f "$tree/bin/normalizer" ] && [ -f "$sp/.hidden.pth" ] || fail "postinstall did not restore the script and the .pth"
[ "$(cat "$sp/pip/__init__.py")" = "pip 26.2" ] || fail "postinstall replaced the new tree's pip"
[ ! -e "$stash" ] || fail "postinstall left $stash: $(find "$stash")"
[ "$(cat "$t/link.log")" = "--root $vol link python315" ] || fail "postinstall relinked: $(cat "$t/link.log" 2>/dev/null)"

stage 26.2
mkdir -p "$sp/requests"; echo user > "$sp/requests/__init__.py"
mkdir -p "$stash/lib/python3.15/site-packages/requests"
if sh "$t/preinstall" 2> "$t/err"; then fail "preinstall passed when the stash already held requests"; fi
grep -q 'already there' "$t/err" && grep -q 'could not be saved' "$t/err" || fail "the refusal said: $(cat "$t/err")"
[ -f "$sp/requests/__init__.py" ] || fail "a refused stash lost requests"
rm -rf "$stash"; mkdir -p "$stash/lib/python3.15/site-packages"
chmod a-w "$stash/lib/python3.15/site-packages"
if sh "$t/preinstall" 2> "$t/err"; then fail "preinstall passed when it could not stash requests"; fi
grep -q 'could not be saved' "$t/err" || fail "the refusal said: $(cat "$t/err")"
[ -f "$sp/requests/__init__.py" ] || fail "a refused stash lost requests"
echo "PASS: hooks stash what pip installed into site-packages and bin/ across an upgrade, restore it without replacing what the new tree ships, relink, and stop an upgrade that cannot stash"
