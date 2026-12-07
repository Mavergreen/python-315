#!/bin/sh
# platform: host-agnostic
#   usage: build/build-host-python.sh --out DIR
#          Builds CPython (UPSTREAM_VERSION) for the machine running this script, with its own cc, from the
#          same verified tarball as the product, into DIR (its prefix), and prints DIR/bin/python3.X. This
#          is the --build-python a cross build of the product runs: a build tool that never ships, so it
#          takes no patches, no static deps and no family toolchain. Reuses DIR when it already holds a
#          python3.X of this version. Works in a fresh $MAVERICKS_BUILD_ROOT/python-315/host-python.XXXXXX,
#          kept only on failure.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
MAVERICKS_ROOT="$(cd "$here/.." && pwd)"; export MAVERICKS_ROOT
. "$here/toolchain.sh"

usage() { echo "usage: build-host-python.sh --out DIR" >&2; exit 2; }
die() { echo "build-host-python: $*" >&2; exit 1; }
out=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --out) [ "$#" -ge 2 ] || usage; out=$2; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$out" ] || usage
case "$out" in /*) ;; *) out="$(pwd)/$out" ;; esac

want="$(tr -d '[:space:]' < "$MAVERICKS_ROOT/UPSTREAM_VERSION")"
mm="$(printf '%s' "$want" | cut -d. -f1,2)"
py="$out/bin/python$mm"
if [ -x "$py" ] && [ "$(env -i PATH=/usr/bin:/bin "$py" -I -c 'import platform; print(platform.python_version())' 2>/dev/null)" = "$want" ]; then
  printf '%s\n' "$py"; exit 0
fi

make="$(command -v make)" || die "no make on PATH"
jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
mkdir -p "$(py_build_root)"
work="$(mktemp -d "$(py_build_root)/host-python.XXXXXX")"
src="$(sh "$here/fetch-cpython.sh" --dest "$work/src")"
mkdir -p "$work/build"
( cd "$work/build" && env -i HOME="$work" PATH=/usr/bin:/bin "$src/configure" --prefix="$out" --without-ensurepip ) \
  > "$work/configure.log" 2>&1 || { tail -40 "$work/configure.log" >&2; die "configure failed ($work/configure.log)"; }
( cd "$work/build" && env -i HOME="$work" PATH=/usr/bin:/bin "$make" -j"$jobs" && env -i HOME="$work" PATH=/usr/bin:/bin "$make" install ) \
  > "$work/make.log" 2>&1 || { tail -40 "$work/make.log" >&2; die "make failed ($work/make.log)"; }
got="$(env -i PATH=/usr/bin:/bin "$py" -I -c 'import platform; print(platform.python_version())')" || die "$py does not run"
[ "$got" = "$want" ] || die "$py is Python $got, not $want"
rm -rf "$work"
printf '%s\n' "$py"
