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

# Rete: niente forwarding/redirect/route dinamiche; egress resta al gateway Wisp.
echo 0 > /proc/sys/net/ipv4/ip_forward 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/conf/all/accept_redirects 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/conf/all/send_redirects 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/conf/all/accept_source_route 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/conf/all/proxy_arp 2>/dev/null || true
echo 1 > /proc/sys/net/ipv4/conf/all/rp_filter 2>/dev/null || true
echo 1 > /proc/sys/net/ipv4/icmp_echo_ignore_broadcasts 2>/dev/null || true
echo 1 > /proc/sys/net/ipv4/tcp_syncookies 2>/dev/null || true
echo 2 > /proc/sys/kernel/unprivileged_bpf_disabled 2>/dev/null || true
# Mem dump devices/log
for f in /proc/kcore /dev/mem /dev/kmem /dev/kmsg /dev/port /proc/sysrq-trigger /dev/fuse /dev/vsock /dev/kvm /dev/net/tun; do
  [ -e "$f" ] && chmod 000 "$f" 2>/dev/null || true
done
