# Ricetta: kernel unkernel custom per syzi-server

Obiettivo dell'immagine:
- `uname`/`/proc/version`/`dmesg` coerenti con un kernel generico **`6.1.0`**
  (niente `7.3.8+`, niente `unkernel@unkernel`);
- hostname di default nel kernel `sandbox` (non `unkernel`);
- LSM **Yama** e **lockdown** abilitati, oltre a `seccomp`/`landlock`/`user_ns`
  già presenti in `kw_defconfig`;
- bundle prodotto: `vendor/build/bundle/unkernel.wasm`, da copiare in
  `syzi-server/node_modules/unkernel/dist/unkernel.wasm`.

> La compilazione **non va fatta su questa macchina**: la ricetta è preparata
> per un PC Windows con **WSL2 Ubuntu 26.04** (o Linux nativo). Il build richiede
> tool ELF Linux, bash, symlink e circa 5-10 GiB liberi in WSL; da Windows nativo
> (PowerShell/MSYS) `setup.sh` non funziona.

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
git commit -m "syzi: kernel 6.1.0 sandbox identity, Yama and lockdown LSM"
git push origin main
```

Cosa cambia:
- `Makefile`: `VERSION=6`, `PATCHLEVEL=1`, `SUBLEVEL=0`, `EXTRAVERSION=` (release `6.1.0`);
- `scripts/setlocalversion`: output vuoto (niente suffisso `+` o hash git);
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
  e cmdline del bundle `... lockdown=integrity` (già modificato nel fork;
  nessun `unkernel@unkernel` nel banner).

### Configurazioni di sicurezza coperte

| Livello | Configurazione | Dove |
|---|---|---|
| Identità kernel | `uname(2)`/`/proc/version`/`/proc/sys/kernel/version`/`dmesg` → `6.1.0`, hostname `sandbox`, niente `7.3.8+`/`unkernel@unkernel` | patch kernel in `kernel/patches/linux/` + `apply-custom.sh` |
| LSM | Yama (`ptrace_scope`), lockdown (`lockdown=integrity`), Landlock | `kw_defconfig` + cmdline bundle |
| Seccomp | `CONFIG_SECCOMP_FILTER` (già nel kernel) + helper statico | `syzi/confine.c` → `syzi/build-confine.sh` → `syzi/confine-aarch64` |
| NoNewPrivs | `prctl(PR_SET_NO_NEW_PRIVS)` + filtro syscall | `syzi/confine.c` |
| Hardening opzioni | niente `PROC_MEM_ALWAYS_FORCE`, `COREDUMP`, `BINFMT_MISC` | `kw_defconfig` |
| Sysctl/proc runtime | `ptrace_scope=1`, `dmesg_restrict=1`, `kptr_restrict=2`, `hidepid=2` | `syzi/guest-init-hardening.sh` (init root del guest) |
| Utente/workspace | uid 1000, no sudo/doas, `/workspace` confinato, snapshot rotanti, API fs confinate, mascheramento `/etc` | già nel codice `syzi-server` |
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
- esporta `KBUILD_BUILD_USER=sandbox` / `KBUILD_BUILD_HOST=localhost`;
- rimuove `vendor/build/kernel` e `vendor/build/kernel-smp` (nuova release/LSM);
- esegue `kernel/build.sh kernel`, `smp`, `base`;
- stampa path e sha256 di `vendor/build/bundle/unkernel.wasm`.

Output: `vendor/build/bundle/unkernel.wasm`.

## 5. Verifica nel guest

```bash
node js/cli.ts --distro alpine --timeout 60 \
  --input '{15}uname -a; cat /proc/version; cat /proc/sys/kernel/osrelease; cat /proc/sys/kernel/version; hostname; grep -E "^(Cap|NoNewPrivs|Seccomp)" /proc/self/status; cat /proc/sys/kernel/yama/ptrace_scope 2>&1; dmesg 2>&1 | head -3\n{4}poweroff\n'
```

Attesi:
- `Linux sandbox 6.1.0 #... SMP ... (sandbox@localhost) aarch64 GNU/Linux`
- `/proc/version` `Linux version 6.1.0 (sandbox@localhost) ...`
- `/proc/sys/kernel/osrelease` `6.1.0`
- nessun `7.3.8+` / `unkernel@unkernel`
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
