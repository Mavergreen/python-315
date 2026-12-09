#!/bin/sh
# platform: host-agnostic
#   usage: build/build-python.sh --arch x86_64|arm64 [--build-python PATH] --stage DIR
#          Builds CPython (UPSTREAM_VERSION) for one arch with py_toolchain's clang22, the static deps from
#          build-deps.sh, openssl35's shared libssl and libcrypto (for _ssl and _hashlib) and, for x86_64,
#          Recaulk, every step in a hermetic environment, and installs it
#          to DIR/usr/local/mavergreen/python315 with install names relative to the tree. An arch other
#          than this host's, and every arch on Linux, is a cross build and needs --build-python: a python3.15 of
#          the same version that runs here (build/build-host-python.sh makes one). Debug info names sources and objects relative to the
#          work directory (-ffile-prefix-map, -oso_prefix), and build/rewrite-config.sh rewrites the
#          installed build configuration, so no installed file names a build-host path. Works in a fresh
#          $MAVERICKS_BUILD_ROOT/python-315/cpython-<arch>.XXXXXX, kept only on failure.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
MAVERICKS_ROOT="$(cd "$here/.." && pwd)"; export MAVERICKS_ROOT
. "$here/toolchain.sh"
. "$here/hermetic-env.sh"

usage() { echo "usage: build-python.sh --arch x86_64|arm64 [--build-python PATH] --stage DIR" >&2; exit 2; }
die() { echo "build-python: $*" >&2; exit 1; }
arch=""; build_python=""; stage=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --arch) [ "$#" -ge 2 ] || usage; arch=$2; shift 2 ;;
    --build-python) [ "$#" -ge 2 ] || usage; build_python=$2; shift 2 ;;
    --stage) [ "$#" -ge 2 ] || usage; stage=$2; shift 2 ;;
    *) usage ;;
  esac
done
case "$arch" in x86_64|arm64) ;; *) usage ;; esac
[ -n "$stage" ] || usage
case "$stage" in /*) ;; *) stage="$(pwd)/$stage" ;; esac

prefix=/usr/local/mavergreen/python315
host_arch="$(uname -m)"
case "$(uname -s)" in
  Darwin) build="$(printf '%s' "$host_arch" | sed 's/^arm64$/aarch64/')-apple-darwin$(uname -r)" ;;
  *) build="$host_arch-pc-linux-gnu"; host_arch=none ;;
esac
cross=""
regen="PYTHON_FOR_REGEN=/usr/bin/false"
if [ "$arch" = "$host_arch" ]; then
  host="$build"
else
  case "$arch" in
    x86_64) host=x86_64-apple-darwin13 ;;
    arm64) host=aarch64-apple-darwin20 ;;
  esac
  [ -n "$build_python" ] || die "--arch $arch on this $host_arch host is a cross build, which needs --build-python"
  case "$build_python" in /*) ;; *) build_python="$(pwd)/$build_python" ;; esac
  [ -x "$build_python" ] || die "--build-python $build_python is not an executable"
  want="$(tr -d '[:space:]' < "$MAVERICKS_ROOT/UPSTREAM_VERSION")"
  got="$(env -i PATH=/usr/bin:/bin "$build_python" -I -c 'import platform; print(platform.python_version())')" \
    || die "--build-python $build_python does not run here"
  [ "$got" = "$want" ] || die "--build-python $build_python is Python $got, not $want"
  darwin_run_test_answers="ac_cv_file__dev_ptmx=yes ac_cv_file__dev_ptc=no ac_cv_buggy_getaddrinfo=no
    ac_cv_computed_gotos=yes ac_cv_aligned_required=no ac_cv_working_tzset=yes
    ac_cv_pthread_system_supported=yes ac_cv_pthread_is_default=yes"
  cross="--with-build-python=$build_python $darwin_run_test_answers"
  regen=""
fi

py_toolchain "$arch"
make="$(sh "$here/build-make.sh")"
jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
mkdir -p "$(py_build_root)"
work="$(mktemp -d "$(py_build_root)/cpython-$arch.XXXXXX")"
mkdir -p "$work/build/Modules"

sh "$here/build-deps.sh" --arch "$arch" --out "$work/deps" >&2
src="$(sh "$here/fetch-cpython.sh" --dest "$work/src")"
for p in "$MAVERICKS_ROOT"/patches/*.patch; do
  [ -f "$p" ] || continue
  ( cd "$src" && /usr/bin/patch -s -p1 -V none -F 0 < "$p" ) || die "${p##*/} does not apply"
done

# platform: HFS+ keeps mtimes in whole seconds, so make ignores a Modules/Setup.local written in the
#           same second as the Makefile configure writes
printf '*disabled*\n_tkinter\n_gdbm\n' > "$work/build/Modules/Setup.local"

cppflags="-I$work/deps/include"
ldflags="-L$work/deps/lib -Wl,-headerpad_max_install_names"
libs=""
if [ "$arch" = x86_64 ]; then
  cppflags="$cppflags -isystem $RECAULK_INCLUDE"
  ldflags="$ldflags -Wl,-dead_strip_dylibs -Wl,-unexported_symbol,___recaulk_*"
  libs="$RECAULK_LIB -framework CoreFoundation -framework Security -framework CoreServices -framework IOKit -lobjc"
  # spec: https://github.com/Mavergreen/recaulk#readme (building a dylib) -- every image that compiles against its headers links librecaulk.a and hides its
  #       ___recaulk_ names; CPython links shared modules with LDFLAGS but not LIBS, so the modules get it here
  ldflags="$ldflags $libs"
fi

srcrel="../${src#"$work"/}"
[ -f "$work/build/$srcrel/configure" ] || die "$src is not under $work, so configure cannot run from build/ by a relative path"
# spec: INGREDIENTS.md "Installed build configuration" -- a relative srcdir keeps getpath's -DVPATH free of build-host paths
# shellcheck disable=SC2086
( cd "$work/build" && py_hermetic /bin/sh "$srcrel/configure" --build="$build" --host="$host" --prefix="$prefix" \
    --enable-shared --without-ensurepip --with-readline=editline --without-system-libmpdec \
    --without-static-libpython --with-openssl="$OPENSSL35" --with-openssl-rpath=no $cross $regen \
    CC="$CC" CPP="$CC -E" CXX="$CXX" AR="$AR" \
    CPPFLAGS="$cppflags" LDFLAGS="$ldflags" LIBS="$libs" ) > "$work/configure.log" 2>&1 || {
  tail -40 "$work/configure.log" >&2; die "configure failed ($work/configure.log)"; }
plat=""
[ -z "$cross" ] || plat="_PYTHON_HOST_PLATFORM=macosx-$MACOSX_DEPLOYMENT_TARGET-$arch"
prefix_maps=""
for d in "$(py_build_root)" "$work" "$src"; do
  for p in "$d" "$(cd -P "$d" && pwd)"; do prefix_maps="$prefix_maps -ffile-prefix-map=$p=."; done
done
# shellcheck disable=SC2086
# spec: https://github.com/python/cpython/blob/v3.15.2/configure.ac ("rpath to libssl and libcrypto") --
#       --with-openssl-rpath asks the build host's ld whether it is GNU's, and a Linux cross build then gives
#       ld64.lld GNU's -rpath= spelling, so configure links no OpenSSL program; the build tree's rpath, which the build's import check needs,
#       goes here instead, and below every image but _ssl's and _hashlib's loses it
( cd "$work/build" && py_hermetic "$make" -j"$jobs" $plat CFLAGS_NODIST="${prefix_maps# }" \
    LDFLAGS_NODIST="-Wl,-oso_prefix,. -Wl,-rpath,$OPENSSL35/lib" ) > "$work/make.log" 2>&1 || {
  tail -40 "$work/make.log" >&2; die "make failed ($work/make.log)"; }
rm -rf "${stage:?}$prefix"
# shellcheck disable=SC2086
( cd "$work/build" && py_hermetic "$make" install DESTDIR="$stage" $plat ) > "$work/install.log" 2>&1 || {
  tail -40 "$work/install.log" >&2; die "make install failed ($work/install.log)"; }

tree="$stage$prefix"
sp="$tree/lib/python$(tr -d "[:space:]" < "$MAVERICKS_ROOT/UPSTREAM_VERSION" | cut -d. -f1,2)/site-packages"
cp "$here/_mavergreen_family.py" "$here/mavergreen-family.pth" "$sp/" || die "could not install the family site-packages hook"
lib="libpython$(tr -d '[:space:]' < "$MAVERICKS_ROOT/UPSTREAM_VERSION" | cut -d. -f1,2).dylib"
[ -f "$tree/lib/$lib" ] || die "make install left no lib/$lib"
INT="$CLANG22_BIN/llvm-install-name-tool"
"$INT" -id "@rpath/$lib" "$tree/lib/$lib"
find "$tree" -type f -exec /usr/bin/file {} + | sed -n 's/: *Mach-O.*//p' | while read -r f; do
  "$CLANG22_BIN/llvm-otool" -L "$f" | sed 1d | awk '{print $1}' | grep -qx "$prefix/lib/$lib" || continue
  rel="${f#"$tree"/}"
  up="$(printf '%s\n' "${rel%/*}" | sed 's|[^/][^/]*|..|g')"
  if "$CLANG22_BIN/llvm-otool" -hv "$f" | grep -q EXECUTE; then
    "$INT" -change "$prefix/lib/$lib" "@rpath/$lib" -add_rpath "@executable_path/$up/lib" -add_rpath "$prefix/lib" "$f"
  else
    "$INT" -change "$prefix/lib/$lib" "@rpath/$lib" -add_rpath "@loader_path/$up/lib" "$f"
  fi
done
# spec: INGREDIENTS.md "Install names" -- _ssl and _hashlib find libssl and libcrypto where the openssl35 pkg
#       installs them; the build tree's rpath, which let the build import them, goes from every image
osslpaths=""
for d in "$OPENSSL35" "$(cd -P "$OPENSSL35" && pwd)"; do osslpaths="$osslpaths $d/lib"; done
find "$tree" -type f -exec /usr/bin/file {} + | sed -n 's/: *Mach-O.*//p' | while read -r f; do
  for d in $osslpaths; do
    "$CLANG22_BIN/llvm-otool" -l "$f" | awk '$1 == "path" { print $2 }' | grep -qxF "$d" || continue
    case "${f##*/}" in
      _ssl.*.so|_hashlib.*.so) "$INT" -rpath "$d" /usr/local/mavergreen/openssl35/lib "$f" ;;
      *) "$INT" -delete_rpath "$d" "$f" ;;
    esac
  done
done
for m in _ssl _hashlib; do
  # spec: https://github.com/python/cpython/blob/v3.15.2/Tools/build/check_extension_modules.py (failed_name) --
  #       a module that fails to import is renamed <name>_failed.<suffix>, which this glob does not match
  ls "$tree"/lib/python*/lib-dynload/"$m".*.so > /dev/null 2>&1 || {
    grep -i -E 'openssl|ssl\.h' "$work/configure.log" >&2 || true
    grep -E "(^|[^A-Za-z])$m([^A-Za-z]|\$)" "$work/make.log" | tail -20 >&2 || true
    die "make install left no working $m module (see $work/make.log)"; }
done
if [ "$arch" = arm64 ] && [ -x /usr/bin/codesign ]; then
  find "$tree" -type f -exec /usr/bin/file {} + | sed -n 's/: *Mach-O.*//p' | while read -r f; do
    "$CLANG22_BIN/llvm-otool" -hv "$f" | grep -q -E 'EXECUTE|DYLIB|BUNDLE' || continue
    # platform: guarded macOS-only call -- inside the [ -x /usr/bin/codesign ] test above
    /usr/bin/codesign --verify -a arm64 "$f" 2>/dev/null && continue
    echo "build-python: re-signing $f ad hoc: its signature did not survive the install-name rewrite" >&2
    # platform: guarded macOS-only call -- inside the [ -x /usr/bin/codesign ] test above
    /usr/bin/codesign --force --sign - -a arm64 "$f"
  done
fi
pyrun="${build_python:-$tree/bin/python3.15}"
# spec: INGREDIENTS.md "pip" -- the pip wheel CPython bundles for ensurepip, installed by the build's own
#       python (-E -s, not -I: pip runs from inside its wheel, whose path -I would leave off sys.path)
set -- "$tree"/lib/python*/ensurepip/_bundled/pip-*.whl
[ "$#" -eq 1 ] && [ -f "$1" ] || die "expected one bundled pip wheel, found: $*"
whl=$1
env -i HOME="$work" PATH=/usr/bin:/bin "$pyrun" -E -s "$whl/pip" install --no-index --no-deps --no-compile \
  --no-cache-dir --disable-pip-version-check --no-warn-script-location --root "$stage" --prefix "$prefix" "$whl" \
  > "$work/pip.log" 2>&1 || { cat "$work/pip.log" >&2; die "could not install the bundled ${whl##*/}"; }
set -- "$sp"/pip-*.dist-info
[ "$#" -eq 1 ] && [ -d "$1" ] || die "installing ${whl##*/} left no one pip-*.dist-info: $*"
# platform: pip records a local wheel's file:// URL, a build-host path, in direct_url.json
rm -f "$1/direct_url.json"
grep -v '/direct_url\.json,' "$1/RECORD" > "$work/RECORD" && cat "$work/RECORD" > "$1/RECORD"
for n in pip pip3 "pip$(tr -d '[:space:]' < "$MAVERICKS_ROOT/UPSTREAM_VERSION" | cut -d. -f1,2)"; do
  sh "$here/pip-wrapper.sh" "$prefix" python315 > "$tree/bin/$n" && chmod 755 "$tree/bin/$n" || die "could not write bin/$n"
done
set -- --arch "$arch" --tree "$tree" --srcdir "$src" --srcdir-relative "$srcrel" --builddir "$work/build" --deps "$work/deps" \
  --build-root "$(py_build_root)" --sdk "$SDKROOT" --clang22 "$CLANG22" --openssl "$OPENSSL35"
[ "$arch" != x86_64 ] || set -- "$@" --recaulk-include "$RECAULK_INCLUDE" --recaulk-libs "$libs"
[ -z "$cross" ] || set -- "$@" --build-python "$build_python"
sh "$here/rewrite-config.sh" "$@" > "$work/rewritten" || die "the installed build configuration still names build-host paths"
while read -r rel; do
  case "$rel" in *.py) ;; *) continue ;; esac
  env -i HOME="$work" PATH=/usr/bin:/bin "$pyrun" -I -m compileall -q -f -o 0 -o 1 -o 2 -d "$prefix/${rel%/*}" "$tree/$rel" \
    > "$work/recompile.log" 2>&1 || { cat "$work/recompile.log" >&2; die "could not recompile the rewritten $rel"; }
done < "$work/rewritten"
env -i HOME="$work" PATH=/usr/bin:/bin "$pyrun" -I -m compileall -q -f -o 0 -o 1 -o 2 -d "$prefix/${sp#"$tree"/}" "$sp/_mavergreen_family.py" \
  > "$work/recompile.log" 2>&1 || { cat "$work/recompile.log" >&2; die "could not compile _mavergreen_family.py"; }
env -i HOME="$work" PATH=/usr/bin:/bin "$pyrun" -I -m compileall -q -f -o 0 -o 1 -o 2 -d "$prefix/${sp#"$tree"/}/pip" "$sp/pip" \
  > "$work/recompile.log" 2>&1 || { cat "$work/recompile.log" >&2; die "could not compile pip"; }
rm -rf "$work"
echo "build-python: $arch staged at $tree" >&2
