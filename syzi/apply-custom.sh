#!/usr/bin/env bash
# Applica le modifiche kernel "syzi" al tree vendor/src/linux-wasm-kernel e
# esporta le patch in kernel/patches/linux/. Eseguire dopo ./setup.sh.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
ksrc="$root/vendor/src/linux-wasm-kernel"

if [ ! -e "$ksrc/.git" ]; then
  echo "vendor/src/linux-wasm-kernel non esiste: esegui prima ./setup.sh" >&2
  exit 1
fi
if ! git -C "$ksrc" rev-parse -q --verify kw-arm64-user >/dev/null; then
  echo "branch kw-arm64-user mancante in $ksrc: esegui prima ./setup.sh" >&2
  exit 1
fi
if [ -n "$(git -C "$ksrc" status --porcelain)" ]; then
  echo "il tree kernel ha modifiche non committate; committa o pulisci prima" >&2
  git -C "$ksrc" status --short
  exit 1
fi

python3 - "$ksrc" <<'PY'
import os, re, sys
from pathlib import Path

ksrc = Path(sys.argv[1])

mk = ksrc / "Makefile"
text = mk.read_text()
for key, val in (("VERSION", "6"), ("PATCHLEVEL", "1"), ("SUBLEVEL", "0")):
    text, n = re.subn(rf"(?m)^{key}\s*=.*$", f"{key} = {val}", text, count=1)
    if n != 1:
        raise SystemExit(f"Makefile: {key} non trovato")
text, n = re.subn(r"(?m)^EXTRAVERSION\s*=.*$", "EXTRAVERSION =", text, count=1)
if n != 1:
    raise SystemExit("Makefile: EXTRAVERSION non trovato")
mk.write_text(text)

sv = ksrc / "scripts/setlocalversion"
sv.write_text("#!/bin/sh\nexit 0\n")
os.chmod(sv, 0o755)

cfg = ksrc / "arch/wasm/configs/kw_defconfig"
ct = cfg.read_text()
ct = ct.replace('CONFIG_DEFAULT_HOSTNAME="unkernel"', 'CONFIG_DEFAULT_HOSTNAME="sandbox"')
# hardening: elimina opzioni discusse (self /proc/mem forzato, core dump, binfmt_misc)
for old, new in (
    ("CONFIG_PROC_MEM_ALWAYS_FORCE=y", "# CONFIG_PROC_MEM_ALWAYS_FORCE is not set"),
    ("CONFIG_COREDUMP=y", "# CONFIG_COREDUMP is not set"),
    ("CONFIG_BINFMT_MISC=y", "# CONFIG_BINFMT_MISC is not set"),
):
    if old in ct:
        ct = ct.replace(old, new)
    elif new not in ct:
        if not ct.endswith("\n"):
            ct += "\n"
        ct += new + "\n"
for line in (
    "CONFIG_SECURITY_YAMA=y",
    "CONFIG_SECURITY_LOCKDOWN_LSM=y",
    'CONFIG_LSM="landlock,yama,lockdown"',
):
    if line not in ct.splitlines():
        if not ct.endswith("\n"):
            ct += "\n"
        ct += line + "\n"
cfg.write_text(ct)
print("kernel files modified: Makefile, scripts/setlocalversion, arch/wasm/configs/kw_defconfig")
PY

if [ -n "$(git -C "$ksrc" status --porcelain)" ]; then
  git -C "$ksrc" add Makefile scripts/setlocalversion arch/wasm/configs/kw_defconfig
  git -C "$ksrc" -c user.name=syzi -c user.email=syzi@localhost \
    commit -m "syzi: 6.1.0 sandbox release and Yama/lockdown LSM" >/dev/null
  echo "commit creato in $ksrc (kw-arm64-user)"
else
  echo "modifiche kernel già presenti: nessun nuovo commit"
fi

./kernel/build.sh patches

echo
echo "Patch esportate in kernel/patches/linux/."
echo "Ora: git add kernel/patches/linux && git commit -m 'syzi: kernel patch' && git push origin main"
echo "Poi: ./syzi/build-custom.sh"
