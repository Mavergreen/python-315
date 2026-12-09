# Python 3.15 for Mavericks

Python runtime for Mac OS X 10.9 Mavericks.

It needs the [openssl35](https://github.com/Mavergreen/openssl-35) and
[ca-certs](https://github.com/Mavergreen/ca-certs) packages installed first: `ssl` and `hashlib` use
OpenSSL 3.5, and trust ca-certs' roots together with the Keychain.

## pip

`pip`, `pip3` and `pip3.15` run this Python's pip, the version CPython bundles, which updates with
this package. Without `sudo`, `pip install` puts packages in your user site (`~/.local`).
With `sudo`, it installs into this Python, and what it installs there is kept when the package updates.
It will not replace pip itself as root; `python3.15 -m venv` gives each environment its own pip.

## Building C extensions

The installed `sysconfig` names the family's compiler and pinned SDK for each architecture, so an
extension build needs both:

- x86_64: [clang22](https://github.com/Mavergreen/clang-22) and `sudo longboat sdk install 10.9`
- arm64: clang22-cross (from the same releases) and `sudo longboat sdk install 11.3`

[Longboat](https://github.com/Mavergreen/longboat) installs the SDKs.

