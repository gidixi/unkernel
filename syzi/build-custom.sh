#!/usr/bin/env bash
# Ricompila kernel custom UP/SMP e bundle dopo ./setup.sh e ./syzi/apply-custom.sh.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ ! -f "$root/vendor/toolchain/bin/wasm-ld" ] || [ ! -e "$root/vendor/src/linux-wasm-kernel/.git" ]; then
  echo "toolchain/tree kernel mancanti: esegui prima ./setup.sh (e poi ./syzi/apply-custom.sh)" >&2
  exit 1
fi

version="$(python3 - "$root/vendor/src/linux-wasm-kernel/Makefile" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
def val(key):
    m = re.search(rf'(?m)^{key}[ \t]*=[ \t]*(\S*)', t)
    return m.group(1) if m else ''
print(f"{val('VERSION')}.{val('PATCHLEVEL')}.{val('SUBLEVEL')}")
PY
)"
if [ -z "$version" ] || [ "$version" = ".." ]; then
  echo "impossibile leggere la versione reale da vendor/src/linux-wasm-kernel/Makefile" >&2
  exit 1
fi
build_name="linux-${version}-syzi"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-syzi}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-$build_name}"
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-$build_name}"
export KBUILD_BUILD_TIMESTAMP="${KBUILD_BUILD_TIMESTAMP:-Sat Jan 1 00:00:00 UTC 2022}"

rm -rf vendor/build/kernel vendor/build/kernel-smp
./kernel/build.sh kernel
./kernel/build.sh smp
./kernel/build.sh base

out="$root/vendor/build/bundle/unkernel.wasm"
cp "$out" "$root/vendor/build/bundle/${build_name}.wasm"
echo
echo "kernel reale: $version | build: $build_name"
echo "bundle custom: $out"
echo "alias: $root/vendor/build/bundle/${build_name}.wasm"
sha256sum "$out"
