// syzi: wrapper seccomp + no_new_privs per i comandi nella VM.
// Compilare static per aarch64 (musl) con syzi/build-confine.sh; nell'immagine
// guest: /usr/local/bin/syzi-confine /bin/sh -c '...' (i figli ereditano il filtro).
#define _GNU_SOURCE
#include <errno.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <unistd.h>

#define DENY_SYSCALL(nr) \
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (nr), 0, 1), \
  BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | (EPERM & SECCOMP_RET_DATA))

static struct sock_filter filter[] = {
  BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_AARCH64, 1, 0),
  BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
  BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
  DENY_SYSCALL(__NR_ptrace),
  DENY_SYSCALL(__NR_process_vm_readv),
  DENY_SYSCALL(__NR_process_vm_writev),
  DENY_SYSCALL(__NR_mount),
  DENY_SYSCALL(__NR_umount2),
  DENY_SYSCALL(__NR_pivot_root),
  DENY_SYSCALL(__NR_unshare),
  DENY_SYSCALL(__NR_setns),
  DENY_SYSCALL(__NR_kexec_load),
#ifdef __NR_kexec_file_load
  DENY_SYSCALL(__NR_kexec_file_load),
#endif
  DENY_SYSCALL(__NR_init_module),
  DENY_SYSCALL(__NR_finit_module),
  DENY_SYSCALL(__NR_delete_module),
  DENY_SYSCALL(__NR_reboot),
  DENY_SYSCALL(__NR_swapon),
  DENY_SYSCALL(__NR_swapoff),
  DENY_SYSCALL(__NR_bpf),
  DENY_SYSCALL(__NR_perf_event_open),
  DENY_SYSCALL(__NR_userfaultfd),
  DENY_SYSCALL(__NR_keyctl),
  DENY_SYSCALL(__NR_add_key),
  DENY_SYSCALL(__NR_request_key),
  DENY_SYSCALL(__NR_open_by_handle_at),
  DENY_SYSCALL(__NR_name_to_handle_at),
  DENY_SYSCALL(__NR_quotactl),
  DENY_SYSCALL(__NR_settimeofday),
  DENY_SYSCALL(__NR_adjtimex),
  DENY_SYSCALL(__NR_clock_settime),
  /* socket(domain, ...): solo domini locali/IP, niente AF_PACKET/AF_VSOCK/AF_ALG/ecc. */
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_socket, 0, 6),
  BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args[0])),
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AF_UNIX, 4, 0),
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AF_INET, 3, 0),
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AF_INET6, 2, 0),
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AF_NETLINK, 1, 0),
  BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | (EACCES & SECCOMP_RET_DATA)),
  BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
};

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: syzi-confine PROGRAM [ARGS...]\n");
    return 2;
  }
  if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) {
    perror("prctl(PR_SET_NO_NEW_PRIVS)");
    return 1;
  }
  (void)prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
  struct sock_fprog prog = {
    .len = (unsigned short)(sizeof(filter) / sizeof(filter[0])),
    .filter = filter,
  };
  if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog) != 0) {
    perror("prctl(PR_SET_SECCOMP)");
    return 1;
  }
  execvp(argv[1], &argv[1]);
  perror("execvp");
  return 127;
}
