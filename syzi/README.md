# Ricetta: kernel unkernel custom per syzi-server

Obiettivo dell'immagine:
- versione kernel **reale** (quella del Makefile Linux del tree, es. `7.3.8`),
  senza suffisso git `+`/hash e senza fingerare un'altra versione;
- nome build **`linux-<versione>-syzi`** (es. `linux-7.3.8-syzi`) in
  `uname -v`/`/proc/version` e come nome dell'artefatto;
- hostname di default nel kernel `sandbox` (non `unkernel`);
- LSM **Yama** e **lockdown** abilitati, oltre a `seccomp`/`landlock`/`user_ns`
  già presenti in `kw_defconfig`;
- bundle prodotto: `vendor/build/bundle/unkernel.wasm`, da copiare in
  `syzi-server/node_modules/unkernel/dist/unkernel.wasm`.

> La compilazione **non va fatta su questa macchina**: la ricetta è preparata
> per un PC Windows con **WSL2 Ubuntu 26.04** (o Linux nativo). Il build richiede
> tool ELF Linux, bash, symlink e circa 5-10 GiB liberi in WSL; da Windows nativo
> (PowerShell/MSYS) `setup.sh` non funziona.

### Trappole del host Windows/WSL (tutte incontrate il 2026-12-19)

- **CRLF**: gli script `syzi/*.sh` e `setup.sh` nel repo Windows hanno fine linea
  CRLF; eseguirli con `bash syzi/x.sh` o `tr -d '\r' < syzi/x.sh | bash`, altrimenti
  falliscono con `env: bash\r` / `set: pipefail: invalid option name`.
- **Symlink `vendor`**: se si vuole l'output su un altro disco (es. `E:\data\build`),
  il symlink deve puntare al percorso **WSL** (`/mnt/e/data/build/vendor`), non a
  quello Windows (`/e/...`): con il percorso sbagliato risolve a un percorso morto
  e `curl` fallisce su `vendor/downloads/...part`.
- **Cache Zig su drvfs**: `zig build` fallisce con `AccessDenied` rinominando dentro
  `.zig-cache` su `/mnt/...`. Spostare entrambe le cache su FS WSL nativo:
  `ln -sfn /home/$USER/kwzigcache .zig-cache` e `ZIG_GLOBAL_CACHE_DIR=/home/$USER/kwglobal`.
- **Symlink del tree kernel**: se `vendor/src/linux-wasm-kernel` è stato clonato su
  Windows, i symlink tracciati (es. `guest/.../bin/bun -> ../shim`) diventano file di
  testo e `install_tree` fallisce con "has no header block". In WSL:
  `git config core.symlinks true` + rm dei path `120000` + `git checkout -- .`.
- **Volume case-insensitive**: su `/mnt/e` le coppie di path che differiscono solo per
  le maiuscole (`net/netfilter/xt_DSCP.c` vs `xt_dscp.c`, ecc.) collidono: `git status`
  nel tree kernel resta sempre "sporco" e il gate di `apply-custom.sh` fallisce.
  Workaround: copia dello script con il primo gate a `false` e il secondo a `true`
  (il commit e l'export delle patch funzionano comunque).

## 1. Preparare WSL2 (PowerShell come amministratore)

```powershell
wsl --install -d Ubuntu-26.04
wsl --set-default Ubuntu-26.04
```

Riavvia, crea l'utente Linux e apri la shell Ubuntu. Installa i prerequisiti
(dentro WSL, dalla cartella del repo):

```bash
cd ~/unkernel
./syzi/wsl-bootstrap.sh
```

Oppure a mano:

```bash
sudo apt-get update
sudo apt-get install -y clang lld llvm cmake ninja-build flex bison m4 bc \
  python3 git curl tar gzip bzip2 xz-utils zstd e2fsprogs patch perl \
  ca-certificates build-essential
clang --version        # serve >= 21 (Ubuntu 26.04 ha clang 21)
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
sudo apt-get install -y nodejs
node -e 'console.log(process.version, typeof WebAssembly.Suspending)'
# atteso: v24.20+ e "function" (JSPI)
```

Clona il fork **dentro il filesystem WSL** (`~`, non `/mnt/c`):

```bash
git clone https://github.com/gidixi/unkernel.git ~/unkernel
cd ~/unkernel
./setup.sh --check
```

## 2. Primo setup (stock)

Serve a scaricare/scompattare in `vendor/` LLVM 22, Zig 0.16, Binaryen,
Linux 7.3.8 + patch unkernel e a costruire il kernel stock:

```bash
./setup.sh
```

Tempo: 15-40 min a seconda del PC. Output atteso: `kernel/build.sh all` e
`Done in ...`.

## 3. Applicare la personalizzazione kernel

`apply-custom.sh` modifica il tree `vendor/src/linux-wasm-kernel` (branch
`kw-arm64-user`), committa i due cambiamenti e li esporta in
`kernel/patches/linux/` (così i prossimi `./setup.sh` li applicano da soli):

```bash
./syzi/apply-custom.sh
git add kernel/patches/linux
git commit -m "syzi: kernel real version + linux-<ver>-syzi build name and LSM hardening"
git push origin main
```

Cosa cambia:
- `Makefile` **non** viene modificato: la versione resta quella reale del
  kernel base (es. `7.3.8`);
- `scripts/setlocalversion`: output vuoto (niente suffisso `+` o hash git,
  quindi `uname -r` = versione reale esatta);
- `arch/wasm/configs/kw_defconfig`:
  - `CONFIG_DEFAULT_HOSTNAME="sandbox"`
  - `CONFIG_SECURITY_YAMA=y`
  - `CONFIG_SECURITY_LOCKDOWN_LSM=y`
  - `CONFIG_LSM="landlock,yama,lockdown"`
  - `# CONFIG_PROC_MEM_ALWAYS_FORCE is not set`
  - `# CONFIG_COREDUMP is not set`
  - `# CONFIG_BINFMT_MISC is not set`
  - restano attivi `CONFIG_SECCOMP=y`, `CONFIG_SECCOMP_FILTER=y`,
    `CONFIG_SECURITY_LANDLOCK=y`, `CONFIG_USER_NS=y` (già in `kw_defconfig`)
- `kernel/build.sh`: default `KBUILD_BUILD_USER=sandbox`, `KBUILD_BUILD_HOST=localhost`
  e cmdline del bundle `... lockdown=integrity` (già modificato nel fork);
- `Makefile`: `filechk_kernel.release = echo $(KERNELVERSION)`: in questo tree
  `KERNELRELEASE` si legge solo da `include/config/kernel.release`, scritto da
  `setlocalversion`; con `setlocalversion` vuoto senza questo fix `UTS_RELEASE`
  resta vuoto (`uname -r` e `/proc/version` senza versione);
- `kw_defconfig`/`kw_smp.config`: via le righe `CONFIG_NFT_*` e `CONFIG_IP_NF_*`,
  che Kconfig scarta con netfilter spento e facevano fallire `check_config`;
- il nome build `linux-<versione>-syzi` viene impostato da `syzi/build-custom.sh`
  tramite `KBUILD_BUILD_VERSION` (e usato come `KBUILD_BUILD_HOST`):
  banner `#linux-7.3.8-syzi`, `/proc/version` `(syzi@linux-7.3.8-syzi)`,
  timestamp fisso `Sat Jan 1 00:00:00 UTC 2022`.

### Configurazioni di sicurezza coperte

| Livello | Configurazione | Dove |
|---|---|---|
| Identità kernel | versione **reale** (`uname -r` = `7.3.8`), build name `linux-7.3.8-syzi` in `uname -v`/`/proc/version`, hostname `sandbox`, niente suffisso `+`/`unkernel@unkernel` | patch kernel in `kernel/patches/linux/` + `apply-custom.sh` + `build-custom.sh` |
| LSM | Yama (`ptrace_scope`), lockdown (`lockdown=integrity`), Landlock | `kw_defconfig` + cmdline bundle |
| Seccomp | `CONFIG_SECCOMP_FILTER` (già nel kernel) + helper statico | `syzi/confine.c` → `syzi/build-confine.sh` → `syzi/confine-aarch64` |
| NoNewPrivs | `prctl(PR_SET_NO_NEW_PRIVS)` + filtro syscall | `syzi/confine.c` |
| Hardening opzioni | niente `PROC_MEM_ALWAYS_FORCE`, `COREDUMP`, `BINFMT_MISC` | `kw_defconfig` |
| Sysctl/proc runtime | `ptrace_scope=1`, `dmesg_restrict=1`, `kptr_restrict=2`, `hidepid=2` | `syzi/guest-init-hardening.sh` (init root del guest) |
| Utente/workspace | uid 1000, no sudo/doas, `/workspace` confinato, snapshot rotanti, API fs confinate, mascheramento `/etc` | già nel codice `syzi-server` |
| Rete kernel | niente BRIDGE/VETH/DUMMY/VXLAN/TUN/NETFILTER/NF_TABLES/IP_MULTICAST/advanced router; niente diag; `socket()` solo AF_UNIX/AF_INET/AF_INET6/AF_NETLINK via seccomp (blocca AF_PACKET/AF_VSOCK/ecc.); sysctl `ip_forward=0`, redirect/route off, `rp_filter=1`; **l'allowlist/egress restano nel gateway Wisp host-side** (il kernel non duplica la policy) | `apply-custom.sh` (`kw_defconfig` + `kw_smp.config`), `syzi/confine.c`, `guest-init-hardening.sh` |
| Mem dump | no `/proc/kcore`, `/dev/mem`/`/dev/kmem`/`/dev/kmsg` 000, no core dump (`CONFIG_COREDUMP` off + `ulimit -c 0`), Yama `ptrace_scope=1`, seccomp blocca ptrace/process_vm_readv, `PR_SET_DUMPABLE=0` | `apply-custom.sh`, `confine.c`, `guest-init-hardening.sh` |
| Non possibile | TPM/IMA/SEV-SNP attestation | manca hardware virtuale nel runtime WASM |

`syzi/confine.c` va compilato e copiato nel guest (es. `/usr/local/bin/syzi-confine`)
e usato per lanciare i comandi dell'agente come incapsulamento
(`syzi-confine /bin/sh -c '...'`); non è ancora cablato in `syzi-server`:
va integrato in `sandbox.mjs`/immagine profilo in un secondo passo.
`CONFIG_USER_NS` resta attivo per compatibilità (bubblewrap/rootless tools);
se non serve lo si può spegnere in `kw_defconfig` riducendo la superficie.

Se `kernel/build.sh` fallisce in `check_config` (una voce non compare in
`.config`), significa che Kconfig ha scartato un'opzione per dipendenze mancanti:
guarda `vendor/build/kernel/.config`, correggi `arch/wasm/configs/kw_defconfig`
in `vendor/src/linux-wasm-kernel`, rifai commit e `./kernel/build.sh patches`.

## 4. Ricompilare il kernel custom e il bundle

```bash
./syzi/build-custom.sh
```

Lo script:
- legge la versione reale da `vendor/src/linux-wasm-kernel/Makefile` e imposta
  `KBUILD_BUILD_VERSION=linux-<versione>-syzi`, `KBUILD_BUILD_HOST=linux-<versione>-syzi`,
  `KBUILD_BUILD_USER=syzi`, timestamp fisso;
- rimuove `vendor/build/kernel` e `vendor/build/kernel-smp` (nuova release/LSM);
- esegue `kernel/build.sh kernel`, `smp`, `base`;
- stampa path e sha256 di `vendor/build/bundle/unkernel.wasm` e crea
  l'alias `vendor/build/bundle/linux-<versione>-syzi.wasm`.

Output: `vendor/build/bundle/unkernel.wasm` / `linux-<versione>-syzi.wasm`.

## 5. Verifica nel guest

```bash
node js/cli.ts --distro alpine --timeout 60 \
  --input '{15}uname -a; cat /proc/version; cat /proc/sys/kernel/osrelease; cat /proc/sys/kernel/version; hostname; grep -E "^(Cap|NoNewPrivs|Seccomp)" /proc/self/status; cat /proc/sys/kernel/yama/ptrace_scope 2>&1; dmesg 2>&1 | head -3\n{4}poweroff\n'
```

Attesi (esempio con versione reale 7.3.8):
- `Linux sandbox 7.3.8 #linux-7.3.8-syzi SMP ... aarch64 GNU/Linux`
- `/proc/version` `Linux version 7.3.8 (syzi@linux-7.3.8-syzi) ... #linux-7.3.8-syzi SMP ...`
- `/proc/sys/kernel/osrelease` e `/proc/sys/kernel/version` coerenti (`7.3.8`, build name)
- nessun `unkernel@unkernel`; la versione non è fingerata
- hostname `sandbox`: oltre a `CONFIG_DEFAULT_HOSTNAME`, il guest rc
  (`guest/base/rootfs/usr/lib/kw/rc`) cadeva su `unkernel` quando `/etc/hostname`
  è vuoto o `localhost`; il fallback è ora `sandbox`
- `ptrace_scope` presente (Yama); per attivarlo a runtime: `echo 1 > /proc/sys/kernel/yama/ptrace_scope`
  (da init root; con lockdown default resta `none` finché non si passa `lockdown=integrity`
  o `confidentiality` sulla cmdline del bundle).

Per usare il bundle custom in `syzi-server` vedi il punto 6.

## 6. Portare il bundle in `syzi-server`

Sul PC Windows / WSL, con il repo `syzi-server` disponibile:

```bash
mkdir -p ../syzi-server/unkernel-custom
cp vendor/build/bundle/unkernel.wasm ../syzi-server/unkernel-custom/unkernel.wasm
sha256sum ../syzi-server/unkernel-custom/unkernel.wasm
```

Nel `Dockerfile` di `syzi-server`, dopo `RUN npm ci --omit=dev`:

```dockerfile
COPY unkernel-custom/unkernel.wasm ./node_modules/unkernel/dist/unkernel.wasm
```

Poi:

```bash
cd ../syzi-server
docker compose up -d --build syzi-server
curl -sS http://127.0.0.1:3100/health
```

Su Android: copia lo stesso `unkernel.wasm` in
`node_modules/unkernel/dist/unkernel.wasm` del server e riavvia con
`syzi-harness restart --sched-sync`.

> Licenza: il kernel e le patch sono GPL-2.0; il fork con `kernel/patches/linux/`
> e le modifiche committate deve restare disponibile (è già il fork `gidixi/unkernel`).

## 7. Modifiche future al kernel

Per cambiare altro codice kernel:

```bash
cd vendor/src/linux-wasm-kernel
# modifica i file
git add -A
git -c user.name=syzi -c user.email=syzi@localhost commit -m "wasm: ..."
cd ../../..
./kernel/build.sh patches
git add kernel/patches/linux && git commit -m "syzi: kernel patch ..." && git push
./syzi/build-custom.sh
```

Non modificare a mano `kernel/patches/linux/`: si esporta con
`./kernel/build.sh patches` dal tree `vendor/src/linux-wasm-kernel`.

## 7-bis. Opzioni di personalizzazione (`apply-custom.sh`)

```bash
SYZI_HEADLESS=1 ./syzi/apply-custom.sh        # toglie anche video/audio/BT/USB/DRM/input/virtio/shm/vsock
SYZI_NO_USER_NS=1 ./syzi/apply-custom.sh      # disattiva CONFIG_USER_NS (niente bubblewrap/rootless)
SYZI_NO_SYSRQ=1 ./syzi/apply-custom.sh        # disattiva CONFIG_MAGIC_SYSRQ
```

- `SYZI_HEADLESS=1` rimuove dalle config (senza toccare `NET/INET/UNIX/PACKET/KWNET`):
  `BT*`, `SOUND*`, `SND*`, `USB*`, `FB*`, `DRM*`, `INPUT*`, `MEDIA*`, `VIDEO_KWCAM`,
  `KWCAM`, `KWSND`, `KWBT`, `KWUSB`, `KWVIRTIO`, `KWSHM`, `KWVSOCK`, `KWFB`, `KWINPUT`.
  Da provare prima con `node js/cli.ts`: console/exec potrebbero usare vsock in
  qualche configurazione.
- Le patch del sorgente includono anche i default **Yama `ptrace_scope=1`** e
  **`kptr_restrict=2`** (`security/yama/yama_lsm.c`, `kernel/kallsyms.c`).
- Se `check_config` segnala un'opzione scartata, va tolta dal frammento o corretta
  la dipendenza; esempio: `CONFIG_DEVMEM`.

## 8. Pulizia / rebuild totale

```bash
# solo output di build (conserva vendor/src e toolchain scaricati)
rm -rf vendor/build/kernel vendor/build/kernel-smp vendor/build/initramfs vendor/build/bundle
./syzi/build-custom.sh

# rebuild completo del toolchain
rm -rf vendor/build/lld22 vendor/toolchain/bin && ./kernel/build.sh toolchain
```

Attenzione a non cancellare `vendor/src/linux-wasm-kernel` senza aver esportato
le patch (`./kernel/build.sh patches` + commit in `kernel/patches/linux/`).

## 9. Buchi ancora da chiudere / checklist

Gia' nella ricetta:
- `CONFIG_PROC_KCORE`, `CONFIG_DEVMEM`, `CONFIG_FUSE_FS`, `CONFIG_COREDUMP`,
  `CONFIG_BINFMT_MISC`, `CONFIG_PROC_MEM_ALWAYS_FORCE`, `CONFIG_USERFAULTFD` off;
- Yama + lockdown + Landlock + `SECURITY_DMESG_RESTRICT` + `LSM`;
- network: bridge/veth/dummy/vxlan/tun/netfilter/nftables/diag off;
- runtime: `/dev/mem`, `/dev/kmsg`, `/dev/fuse`, `/dev/vsock`, `/dev/kvm`,
  `/dev/net/tun`, `/proc/kcore`, `/proc/sysrq-trigger` a `000`.

Da completare (richiedono una modifica a `syzi-server`, non al wasm):
1. **Seccomp/NoNewPrivs** — compilare `syzi/confine.c` con `syzi/build-confine.sh`,
   copiare `confine-aarch64` nel guest (es. `/usr/local/bin/syzi-confine`, `0755`)
   e avvolgerci i comandi/PTY in `sandbox.mjs`:
   `syzi-confine /bin/sh -c '<comando>'`. Attesi: `Seccomp: 2`, `NoNewPrivs: 1`,
   `Seccomp_filters: 1`, blocchi `ptrace`/`process_vm_readv`/`mount`/`unshare` e
   domini socket non ammessi (`AF_PACKET`/`AF_VSOCK`).
2. **Yama default `ptrace_scope=1` e `kptr_restrict=2` nel kernel** (oggi l'init li
   imposta a runtime): dopo `./setup.sh` si possono patchare i default in
   `security/yama/yama_lsm.c` / `kernel/kallsyms.c` e riesportare con
   `./kernel/build.sh patches`; cosi' valgono anche se l'init non parte.
3. **Profilo headless opzionale**: se `syzi-server` non usa graphical/audio/camera/
   bluetooth/USB/vsock/shm/virtio, si possono spegnere in `kw_defconfig`:
   `KWCAM`, `KWSND`, `KWBT`, `KWUSB`, `KWFB`, `KWINPUT`, `KWVIRTIO`, `KWSHM`,
   `KWVSOCK` (e `CONFIG_USER_NS` se non serve bubblewrap). Da provare prima con
   `node js/cli.ts` perche' `exec`/console potrebbero dipendere da vsock in alcune
   configurazioni.
4. **Rootfs read-only / mount 000** per credenziali: da valutare sul guest
   (mount bind ro o rimontaggio dopo l'init); non serve per i segreti Vault pinned
   perche' restano host-side.

Dopo la build verificare: `grep -E 'Seccomp|NoNewPrivs' /proc/self/status`,
`ls -l /dev/fuse /proc/kcore /dev/mem`, `cat /proc/sys/kernel/yama/ptrace_scope`.
