# The full arm64 regression suite, by hand

modern-smoke runs only `tests/modern-smoke-tests.txt` in CI. The whole suite runs once per upstream
version, by hand, on the family's arm64 Mac, against the installed release:

```sh
sudo installer -pkg python-<version>.pkg -target /
sudo tar -xzof python-<version>-tests.tar.gz -C /usr/local/mavergreen/python315
REGRTEST_CONTEXT=installed sh tests/regrtest.sh /usr/local/mavergreen/python315/bin/python3.15 \
  tests/known-failures/arm64.txt
```

A run that fails a test `arm64.txt` does not list, or passes one it does, is fixed in `arm64.txt` (or
in the product) before the next release. Each run adds a row.

| Upstream | Release | Date | Mac, macOS | Result |
|---|---|---|---|---|
