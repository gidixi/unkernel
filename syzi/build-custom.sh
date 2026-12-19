#!/usr/bin/env bash
# Ricompila kernel custom UP/SMP e bundle dopo ./setup.sh e ./syzi/apply-custom.sh.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ ! -f "$root/vendor/toolchain/bin/wasm-ld" ] || [ ! -e "$root/vendor/src/linux-wasm-kernel/.git" ]; then
  echo "toolchain/tree kernel mancanti: esegui prima ./setup.sh (e poi ./syzi/apply-custom.sh)" >&2
  exit 1
fi

export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-sandbox}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-localhost}"

rm -rf vendor/build/kernel vendor/build/kernel-smp
./kernel/build.sh kernel
./kernel/build.sh smp
./kernel/build.sh base

out="$root/vendor/build/bundle/unkernel.wasm"
echo
echo "bundle custom: $out"
sha256sum "$out"
