#!/bin/bash
# Generate literal here-documents; the release needs no source checkout.
set -euo pipefail
mkdir -p dist
{
  cat src/{main,detect,network,boot,install}.sh
  echo 'assets() {'
  for name in partition finish setup firstboot; do
    echo "  cat >\"\$overlay/dd-$name\" <<'ASSET'"
    cat "src/assets/$name.sh"
    echo ASSET
  done
  echo "  cat >\"\$overlay/dd-unit\" <<'ASSET'"
  cat src/assets/firstboot.service
  echo ASSET
  echo "  cat >\"\$overlay/preseed.cfg\" <<'ASSET'"
  cat src/assets/preseed.cfg
  echo ASSET
  echo "  base64 -d >\"\$work/archive.gpg\" <<'ASSET'"
  cat src/assets/debian-archive.gpg.b64
  echo ASSET
  echo '}'
  echo 'main "$@"'
} >dist/reinstall.sh
chmod 755 dist/reinstall.sh
cd dist
sha256sum reinstall.sh >SHA256SUMS
