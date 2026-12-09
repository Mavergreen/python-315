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

# spec: build/hooks.sh "A tree from before the list" -- 3.15.2-mavericks.8's shape, plus what a user put there
rm -rf "$tree" "$t/link.log"; mkdir -p "$sp/__pycache__" "$tree/bin"
for f in README.txt _mavergreen_family.py mavergreen-family.pth; do : > "$sp/$f"; done
for f in pydoc3 pydoc3.15 python3-config python3.15-config python3.15; do : > "$tree/bin/$f"; done
ln -s python3.15 "$tree/bin/python"; ln -s python3.15 "$tree/bin/python3"
mkdir -p "$sp/pip" "$sp/pip-25.0.dist-info" "$sp/requests"; echo old > "$sp/pip/__init__.py"; echo user > "$sp/requests/__init__.py"
: > "$tree/bin/pip3"; : > "$tree/bin/pip3.15"; printf '#!/bin/sh\n' > "$tree/bin/normalizer"
sh "$t/preinstall" || fail "preinstall of a tree without the list failed"
for e in lib/python3.15/site-packages/requests bin/normalizer; do
  [ -e "$stash/$e" ] && [ ! -e "$tree/$e" ] || fail "preinstall of a tree without the list did not stash $e"
done
for e in lib/python3.15/site-packages/pip lib/python3.15/site-packages/pip-25.0.dist-info bin/pip3 bin/python bin/pydoc3 \
    lib/python3.15/site-packages/_mavergreen_family.py lib/python3.15/site-packages/__pycache__; do
  [ ! -e "$stash/$e" ] && [ ! -L "$stash/$e" ] || fail "preinstall of a tree without the list stashed $e, which that release shipped or the new pip supersedes"
done
stage 26.2
sh "$t/postinstall" 2> "$t/err" || fail "postinstall after a tree without the list failed"
[ "$(cat "$sp/requests/__init__.py")" = user ] && [ -f "$tree/bin/normalizer" ] || fail "the first upgrade lost what the user installed"
[ ! -d "$sp/pip-25.0.dist-info" ] || fail "the user's ensurepip dist-info came back beside the shipped pip"
[ ! -e "$stash" ] || fail "postinstall left $stash"

stage 26.2
mkdir -p "$stash/bin" "$stash/lib/python3.15/site-packages/fresh"; echo mine > "$stash/bin/pip"
sh "$t/postinstall" 2> "$t/err" || fail "postinstall with a superseded entry failed"
[ "$(cat "$tree/bin/pip")" = '#!/bin/sh' ] || fail "postinstall replaced the shipped bin/pip"
[ -d "$sp/fresh" ] || fail "postinstall did not restore fresh beside a superseded entry"
[ ! -e "$stash" ] || fail "a superseded entry stayed in $stash, which would stop the next upgrade"
sup="$(ls -d "$vol/usr/local/mavergreen/var/python315/pip-superseded"/*/bin/pip)" && [ "$(cat "$sup")" = mine ] \
  || fail "the superseded bin/pip was not kept under pip-superseded"
grep -q 'this release ships one' "$t/err" || fail "postinstall did not say where the superseded bin/pip went: $(cat "$t/err")"
sup2="$vol/usr/local/mavergreen/var/python315/pip-superseded"
for i in 1 2; do
  stage 26.2
  mkdir -p "$stash/lib/python3.15/site-packages/pip" "$stash/bin"; echo "mine $i" > "$stash/bin/pip"
  # platform: a fixed clock puts both upgrades in one second, as two fast upgrades would be
  printf '#!/bin/sh\necho 20261209T000000Z\n' > "$t/stub-date"; chmod 755 "$t/stub-date"; mkdir -p "$t/dbin"; cp "$t/stub-date" "$t/dbin/date"
  PATH="$t/dbin:$PATH" sh "$t/postinstall" 2> "$t/err" || fail "postinstall $i in one second failed: $(cat "$t/err")"
  [ ! -e "$stash" ] || fail "postinstall $i in one second left $stash: $(find "$stash")"
done
[ "$(cat "$sup2/20261209T000000Z/bin/pip")" = "mine 1" ] && [ "$(cat "$sup2/20261209T000000Z.2/bin/pip")" = "mine 2" ] \
  || fail "two upgrades in one second did not keep both superseded entries apart: $(find "$sup2")"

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
echo "PASS: hooks stash what pip installed into site-packages and bin/ across an upgrade, from a tree with or without the shipped list, restore it without replacing what the new tree ships, keep what it supersedes aside, relink, and stop an upgrade that cannot stash"
