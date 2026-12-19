#!/usr/bin/env bash
# Prerequisiti per compilare unkernel in WSL2 Ubuntu (eseguire nella shell WSL).
set -euo pipefail

if ! command -v apt-get >/dev/null 2>&1; then
  echo "Serve una distro WSL/Debian/Ubuntu con apt-get" >&2
  exit 1
fi
SUDO=""
if [ "$(id -u)" -ne 0 ]; then SUDO="sudo"; fi

$SUDO apt-get update
$SUDO apt-get install -y clang lld llvm cmake ninja-build flex bison m4 bc \
  python3 git curl tar gzip bzip2 xz-utils zstd e2fsprogs patch perl \
  ca-certificates build-essential

clang_major="$(clang --version | sed -n 's/.*clang version \([0-9]*\).*/\1/p' | head -1)"
if [ "${clang_major:-0}" -lt 21 ]; then
  echo "clang trovato: ${clang_major:-nessuno}; serve >= 21 (Ubuntu 26.04)." >&2
  echo "Su Ubuntu 24.04 installa clang-21 da apt.llvm.org o usa Ubuntu 26.04." >&2
  exit 1
fi

node_ok=0
if command -v node >/dev/null 2>&1; then
  node_major="$(node -p 'process.versions.node.split(".")[0]')"
  jspi="$(node -e 'process.stdout.write(typeof WebAssembly.Suspending)' 2>/dev/null || echo missing)"
  if [ "${node_major:-0}" -ge 24 ] && [ "$jspi" = "function" ]; then node_ok=1; fi
fi
if [ "$node_ok" -ne 1 ]; then
  curl -fsSL https://deb.nodesource.com/setup_24.x | $SUDO -E bash -
  $SUDO apt-get install -y nodejs
fi
node -e 'console.log("node", process.version, "JSPI:", typeof WebAssembly.Suspending)'
if [ "$(node -e 'process.stdout.write(typeof WebAssembly.Suspending)')" != "function" ]; then
  echo "Node non ha JSPI: serve Node >= 24.20 (https://nodejs.org/dist/latest-v24.x/)" >&2
  exit 1
fi

echo "Prerequisiti OK. Ora: cd ~/unkernel && ./setup.sh --check && ./setup.sh"
