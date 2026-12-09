#!/bin/sh
# platform: host-agnostic
#   usage: sh build/pip-wrapper.sh <prefix> <product>
#          Prints the sh wrapper that bin/pip, bin/pip3 and bin/pip3.15 are: <prefix>/bin/python3.15 -m pip,
#          with pip's version check off, since pip updates with the <product> pkg. It refuses, as root,
#          to install, upgrade or uninstall pip itself into the prefix, which would replace what the pkg
#          ships. It execs, except after an install or uninstall run as root, when it relinks <product> so
#          the commands pip added or removed in <prefix>/bin reach the link farm: link first (a refusal
#          changes nothing and is shown), and only then unlink+link to prune removed commands. A user
#          who is not root and cannot write the prefix gets pip's own fallback, a user install.
set -eu
prefix="${1:?usage: pip-wrapper.sh <prefix> <product>}"; product="${2:?product}"
helper="${MAVERGREEN_HELPER:-/usr/local/bin/mavergreen}"
cat <<WRAPPER
#!/bin/sh
PIP_DISABLE_PIP_VERSION_CHECK=1; export PIP_DISABLE_PIP_VERSION_CHECK
py="$prefix/bin/python3.15"
sub=; ownpkg=no; user=no; skip=no
for a in "\$@"; do
  if [ "\$skip" = yes ]; then skip=no; continue; fi
  case "\$a" in
    --) break ;;
    --user|--target|--target=*|--prefix|--prefix=*|--root|--root=*) user=yes; case "\$a" in --target|--prefix|--root) skip=yes ;; esac ;;
    -t) user=yes; skip=yes ;;
    -r|--requirement|-c|--constraint|-e|--editable|-f|--find-links|-i|--index-url|--extra-index-url|--python|--cache-dir|--log) skip=yes ;;
    -*) ;;
    *) if [ -z "\$sub" ]; then sub="\$a"
       else
         n="\$(printf '%s\n' "\$a" | tr 'A-Z_.' 'a-z--' | sed 's/[[<>=!~ ;@].*//')"
         [ "\$n" = pip ] && ownpkg=yes
       fi ;;
  esac
done
case "\$sub" in install|uninstall) ;; *) ownpkg=no ;; esac
root=no; [ "\$(id -u)" = 0 ] && root=yes
if [ "\$root" = yes ] && [ "\$user" = no ] && [ "\$ownpkg" = yes ]; then
  echo "$product: pip updates with the $product pkg, not with pip \$sub pip" >&2
  exit 1
fi
if [ "\$root" = yes ] && [ "\$user" = no ] && [ -x "$helper" ]; then
  case "\$sub" in
    install|uninstall)
      "\$py" -m pip "\$@"
      rc=\$?
      if "$helper" link $product >/dev/null; then
        { "$helper" unlink $product && "$helper" link $product; } >/dev/null \\
          || echo "$product: could not prune removed commands; run: sudo mavergreen link $product" >&2
      else
        echo "$product: its new commands are not on PATH (see above)" >&2
      fi
      exit \$rc ;;
  esac
fi
exec "\$py" -m pip "\$@"
WRAPPER
