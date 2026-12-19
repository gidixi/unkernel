#!/bin/sh
# Snippet da eseguire come root nel boot della VM syzi-server (sandbox.mjs),
# dopo il mount di /proc e PRIMA di lanciare i comandi utente.
# Non e' un installer: va incorporato nel comando di init del guest.
echo 1 > /proc/sys/kernel/yama/ptrace_scope 2>/dev/null || true
echo 1 > /proc/sys/kernel/dmesg_restrict 2>/dev/null || true
echo 2 > /proc/sys/kernel/kptr_restrict 2>/dev/null || true
mount -o remount,hidepid=2 /proc 2>/dev/null || true
# Opzionale: rootfs in sola lettura (rompe apk add/pip install nel guest)
# mount -o remount,ro / 2>/dev/null || true
