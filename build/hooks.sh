#!/bin/sh
# platform: host-agnostic
#   usage: sh build/hooks.sh <preinstall|postinstall> <prefix> <product>
#          Prints this product's hook body for stage_product.sh --preinstall-hook/--postinstall-hook, for
#          what was installed into the prefix as root (pip, or before pip shipped, ensurepip). Every tree
#          lists what it shipped, one path relative to <prefix> a line, in
#          lib/python3.15/mavergreen-shipped.txt (build/package-pkg.sh writes it). A tree from before the
#          list (3.15.2-mavericks.8 and earlier) is read by what those releases shipped there, and a pip
#          the user installed into it (its pip, pip-*.dist-info and pip, pip3 and pip3.15 commands) counts
#          as shipped: the new tree's pip supersedes it.
#          preinstall stashes each entry of the installed tree's lib/python3.15/site-packages and bin/
#          that is not shipped under var/<product>/pip-globals, which survives the upgrade's removal of the
#          tree, and stops the upgrade if it cannot, or if the stash already holds that name.
#          postinstall puts each back where the new tree has nothing by that name; one the new tree
#          supersedes goes to var/<product>/pip-superseded/<time>/ (<time>.2, .3 and on when that is taken), said on stderr, so the stash is empty
#          for the next upgrade. Then it relinks the product. Hooks see Installer's target volume as $ROOT.
set -eu
kind="${1:?usage: hooks.sh <preinstall|postinstall> <prefix> <product>}"; prefix="${2:?prefix}"; product="${3:?product}"
cat <<HEAD
_tree="\$ROOT$prefix"
_var="\$ROOT/usr/local/mavergreen/var/$product"
_stash="\$_var/pip-globals"
_list="\$_tree/lib/python3.15/mavergreen-shipped.txt"
HEAD
case "$kind" in
  preinstall) cat <<'PRE'
_shipped() {
  if [ -f "$_list" ]; then grep -q -x -F "$1" "$_list"; return; fi
  # spec: build/hooks.sh "A tree from before the list" -- what 3.15.2-mavericks.8 and earlier shipped there
  case "$1" in
    lib/python3.15/site-packages/README.txt|lib/python3.15/site-packages/__pycache__) return 0 ;;
    lib/python3.15/site-packages/_mavergreen_family.py|lib/python3.15/site-packages/mavergreen-family.pth) return 0 ;;
    lib/python3.15/site-packages/pip|lib/python3.15/site-packages/pip-*.dist-info) return 0 ;;
    bin/python|bin/python3|bin/python3.15|bin/python3-config|bin/python3.15-config) return 0 ;;
    bin/pydoc3|bin/pydoc3.15|bin/idle3|bin/idle3.15|bin/pip|bin/pip3|bin/pip3.15) return 0 ;;
  esac
  return 1
}
_rc=0
if [ -d "$_tree" ]; then
  for _d in lib/python3.15/site-packages bin; do
    for _e in "$_tree/$_d"/* "$_tree/$_d"/.[!.]*; do
      [ -e "$_e" ] || [ -L "$_e" ] || continue
      _rel="$_d/${_e##*/}"
      _shipped "$_rel" && continue
      mkdir -p "$_stash/$_d" || { _rc=1; continue; }
      if [ -e "$_stash/$_rel" ] || [ -L "$_stash/$_rel" ]; then
        echo "$_stash/$_rel is already there, from an upgrade that did not finish" >&2; _rc=1
      else
        mv "$_e" "$_stash/$_rel" || _rc=1
      fi
    done
  done
  [ "$_rc" -eq 0 ] || echo "what was installed into $_tree could not be saved under $_stash; stopping so the upgrade cannot delete it" >&2
fi
[ "$_rc" -eq 0 ]
PRE
  ;;
  postinstall) cat <<'POST'
if [ -d "$_stash" ]; then
  _sup="$_var/pip-superseded/$(date -u +%Y%m%dT%H%M%SZ)"; _n=1; _b="$_sup"
  while [ -e "$_sup" ] || [ -L "$_sup" ]; do _n=$((_n + 1)); _sup="$_b.$_n"; done
  for _d in lib/python3.15/site-packages bin; do
    for _e in "$_stash/$_d"/* "$_stash/$_d"/.[!.]*; do
      [ -e "$_e" ] || [ -L "$_e" ] || continue
      if [ -e "$_tree/$_d/${_e##*/}" ] || [ -L "$_tree/$_d/${_e##*/}" ]; then
        mkdir -p "$_sup/$_d" && mv "$_e" "$_sup/$_d/" \
          && echo "$_d/${_e##*/}: this release ships one; yours is in $_sup/$_d" >&2
      else
        mv "$_e" "$_tree/$_d/"
      fi
    done
    rmdir "$_stash/$_d" 2>/dev/null || true
  done
  rmdir "$_stash/lib/python3.15" "$_stash/lib" "$_stash" 2>/dev/null || true
POST
  printf '  if [ -n "$ROOT" ]; then "$ROOT/usr/local/bin/mavergreen" --root "$ROOT" link %s; else /usr/local/bin/mavergreen link %s; fi >/dev/null \\\n    || echo "%s: restored installs are not all on PATH (see above)" >&2\nfi\n' "$product" "$product" "$product"
  ;;
  *) echo "hooks.sh: unknown hook '$kind'" >&2; exit 2 ;;
esac
