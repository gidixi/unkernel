#!/usr/bin/env bash
# Compila syzi/confine.c in un binario statico aarch64-musl per il guest.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
zig="${ZIG:-$root/vendor/toolchain/zig/zig}"
if [ ! -x "$zig" ]; then
  echo "Zig non trovato in $zig: esegui prima ./setup.sh" >&2
  exit 1
fi
out="$root/syzi/confine-aarch64"
"$zig" cc -target aarch64-linux-musl -static -O2 -Wall -Wextra \
  "$root/syzi/confine.c" -o "$out"
file "$out" 2>/dev/null || true
sha256sum "$out"
