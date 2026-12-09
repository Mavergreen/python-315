#!/bin/sh
# platform: host-agnostic
#   usage: sh build/hooks.sh <preinstall|postinstall> <prefix> <product>
#          Prints this product's hook body for stage_product.sh --preinstall-hook/--postinstall-hook, for
#          what pip installed into the prefix as root. Every tree lists what it shipped, one path relative
#          to <prefix> a line, in lib/python3.15/mavergreen-shipped.txt (build/package-pkg.sh writes it).
#          preinstall stashes each entry of the installed tree's lib/python3.15/site-packages and bin/
#          that its list does not name under var/<product>/pip-globals, which survives the upgrade's
#          removal of the tree, and stops the upgrade if it cannot, or if the stash already holds that
#          name. postinstall puts each back where the new tree has nothing by that name, and relinks the
#          product. A tree without the list (one that predates pip) has nothing of pip's to stash. Hooks
#          see Installer's target volume as $ROOT.
set -eu
kind="${1:?usage: hooks.sh <preinstall|postinstall> <prefix> <product>}"; prefix="${2:?prefix}"; product="${3:?product}"
cat <<HEAD
_tree="\$ROOT$prefix"
_stash="\$ROOT/usr/local/mavergreen/var/$product/pip-globals"
_list="\$_tree/lib/python3.15/mavergreen-shipped.txt"
HEAD
case "$kind" in
  preinstall) cat <<'PRE'
_rc=0
if [ -f "$_list" ]; then
  for _d in lib/python3.15/site-packages bin; do
    for _e in "$_tree/$_d"/* "$_tree/$_d"/.[!.]*; do
      [ -e "$_e" ] || [ -L "$_e" ] || continue
      _rel="$_d/${_e##*/}"
      grep -q -x -F "$_rel" "$_list" && continue
      mkdir -p "$_stash/$_d" || { _rc=1; continue; }
      if [ -e "$_stash/$_rel" ] || [ -L "$_stash/$_rel" ]; then
        echo "$_stash/$_rel is already there, from an upgrade that did not finish" >&2; _rc=1
      else
        mv "$_e" "$_stash/$_rel" || _rc=1
      fi
    done
  done
  [ "$_rc" -eq 0 ] || echo "what pip installed into $_tree could not be saved under $_stash; stopping so the upgrade cannot delete it" >&2
fi
[ "$_rc" -eq 0 ]
PRE
  ;;
  postinstall) cat <<'POST'
if [ -d "$_stash" ]; then
  for _d in lib/python3.15/site-packages bin; do
    for _e in "$_stash/$_d"/* "$_stash/$_d"/.[!.]*; do
      [ -e "$_e" ] || [ -L "$_e" ] || continue
      [ -e "$_tree/$_d/${_e##*/}" ] || [ -L "$_tree/$_d/${_e##*/}" ] || mv "$_e" "$_tree/$_d/"
    done
    rmdir "$_stash/$_d" 2>/dev/null || true
  done
  rmdir "$_stash/lib/python3.15" "$_stash/lib" "$_stash" 2>/dev/null || true
POST
  printf '  if [ -n "$ROOT" ]; then "$ROOT/usr/local/bin/mavergreen" --root "$ROOT" link %s; else /usr/local/bin/mavergreen link %s; fi >/dev/null \\\n    || echo "%s: restored pip installs are not all on PATH (see above)" >&2\nfi\n' "$product" "$product" "$product"
  ;;
  *) echo "hooks.sh: unknown hook '$kind'" >&2; exit 2 ;;
esac
