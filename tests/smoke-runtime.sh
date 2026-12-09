#!/bin/sh
# platform: macOS-only -- runs the product's python, which is a macOS build
#   usage: PY_STAGE=DIR tests/smoke-runtime.sh
#          Runs the python315 tree under DIR (a stage from build/build-python.sh, or / for an installed
#          tree) on this host: every required module imports, the platform is right, ssl and _hashlib
#          load openssl35's libssl and libcrypto from its pkg and trust what ca-certs' bundle holds, hashlib
#          works, and pip, the version CPython bundles, installs a local wheel into a user site. With
#          PY_SMOKE_NETWORK=1, pip also downloads from PyPI over TLS. Needs the openssl35 and ca-certs pkgs installed (python315's pkg
#          requires them) but neither clang22 nor shipyard, so a 10.9 guest with those runs it; tests/smoke-test.sh runs it after its static checks when this host can run the
#          stage's arch. Exits 77 when PY_STAGE is unset.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
fail() { echo "FAIL: $*"; exit 1; }

[ -n "${PY_STAGE:-}" ] || { echo "SKIP: set PY_STAGE to a stage from build/build-python.sh, or / for an installed tree"; exit 77; }
py="${PY_STAGE%/}/usr/local/mavergreen/python315/bin/python3.15"
[ -x "$py" ] || fail "no $py"
t="$(mktemp -d "${TMPDIR:-/tmp}/smoke-runtime.XXXXXX")"
trap 'rm -rf "$t"' EXIT

run() { env -i HOME="$t" PATH=/usr/bin:/bin "$py" -I "$@"; }
while read -r m; do
  run -c "import $m" > "$t/imp" 2>&1 || { cat "$t/imp"; fail "import $m"; }
done < "$here/fixtures/required-modules.txt"
mac="$(run -c 'import platform; print(platform.mac_ver()[0])')"
[ -n "$mac" ] || fail "platform.mac_ver() is empty"
machine="$(run -c 'import platform; print(platform.machine())')"
case "$machine" in
  x86_64) want=macosx-10.9-x86_64 ;;
  arm64) want=macosx-11.0-arm64 ;;
  *) fail "platform.machine() is '$machine'" ;;
esac
plat="$(run -c 'import sysconfig; print(sysconfig.get_platform())')"
[ "$plat" = "$want" ] || fail "sysconfig.get_platform() is '$plat', not '$want'"
# spec: INGREDIENTS.md "Trust" -- the default verify paths are openssl35's, whose cert.pem is ca-certs' bundle
run -c "
import ssl, _hashlib
ossl = '/usr/local/mavergreen/openssl35'
assert ssl.OPENSSL_VERSION.startswith('OpenSSL 3.5.'), ssl.OPENSSL_VERSION
p = ssl.get_default_verify_paths()
assert p.openssl_cafile == ossl + '/etc/ssl/cert.pem', p
ctx = ssl.create_default_context()
n = ctx.cert_store_stats()['x509_ca']
assert n >= 100, f'the default context trusts {n} CAs'
assert _hashlib.new('sha256', b'').hexdigest() == 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'
print(ssl.OPENSSL_VERSION, n)" > "$t/ssl" 2>&1 || { cat "$t/ssl"; fail "ssl and _hashlib do not use openssl35 and ca-certs"; }
bundled="$(cd "${py%/bin/*}"/lib/python3.15/ensurepip/_bundled && ls pip-*.whl)"
bundled="${bundled#pip-}"; bundled="${bundled%%-*}"
run -m pip --version > "$t/pip" 2>&1 || { cat "$t/pip"; fail "python3.15 -m pip --version"; }
case "$(cat "$t/pip")" in "pip $bundled from "*"/python315/lib/python3.15/site-packages/pip "*) ;;
  *) fail "python3.15 -m pip --version said '$(cat "$t/pip")', not the bundled pip $bundled in the prefix" ;; esac
# spec: INGREDIENTS.md "pip" -- a user without rights to the prefix installs into their user site
mkdir -p "$t/whl"
run -c "
import zipfile, base64, hashlib
files = {'mavergreen_smoke.py': b'ANSWER = 42\n',
         'mavergreen_smoke-1.0.dist-info/METADATA': b'Metadata-Version: 2.1\nName: mavergreen-smoke\nVersion: 1.0\n',
         'mavergreen_smoke-1.0.dist-info/WHEEL': b'Wheel-Version: 1.0\nGenerator: smoke\nRoot-Is-Purelib: true\nTag: py3-none-any\n'}
rec = ''.join('%s,sha256=%s,%d\n' % (n, base64.urlsafe_b64encode(hashlib.sha256(d).digest()).rstrip(b'=').decode(), len(d)) for n, d in files.items())
with zipfile.ZipFile('$t/whl/mavergreen_smoke-1.0-py3-none-any.whl', 'w') as z:
    for n, d in files.items(): z.writestr(n, d)
    z.writestr('mavergreen_smoke-1.0.dist-info/RECORD', rec + 'mavergreen_smoke-1.0.dist-info/RECORD,,\n')"
env -i HOME="$t" PATH=/usr/bin:/bin PYTHONUSERBASE="$t/ub" "$py" -m pip install --user --no-index --no-cache-dir \
  "$t/whl/mavergreen_smoke-1.0-py3-none-any.whl" > "$t/pipi" 2>&1 || { cat "$t/pipi"; fail "pip install --user of a local wheel"; }
ans="$(env -i HOME="$t" PATH=/usr/bin:/bin PYTHONUSERBASE="$t/ub" "$py" -c 'import mavergreen_smoke; print(mavergreen_smoke.ANSWER)')" \
  || fail "the user-installed wheel does not import"
[ "$ans" = 42 ] || fail "the user-installed wheel says '$ans'"
net=""
if [ "${PY_SMOKE_NETWORK:-}" = 1 ]; then
  run -m pip download --no-deps --no-cache-dir -d "$t/dl" pip > "$t/pipd" 2>&1 || { cat "$t/pipd"; fail "pip download from PyPI"; }
  net=", downloads from PyPI"
fi
sha="$(run -c 'import hashlib; print(hashlib.sha256(b"").hexdigest())')"
[ "$sha" = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 ] || fail "hashlib.sha256(b'') is '$sha'"
echo "PASS runtime ($machine on $mac): $(wc -l < "$here/fixtures/required-modules.txt" | tr -d ' ') required modules import, $plat, ssl and _hashlib on $(cut -d' ' -f1-2 < "$t/ssl") trusting $(awk '{ print $NF }' "$t/ssl") CAs, pip $bundled installs a wheel per-user$net, sha256 works"
