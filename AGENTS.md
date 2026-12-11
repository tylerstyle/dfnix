# AI Agent & Pair Programming Guidelines for `dfnix`

This document contains critical architectural context, repository boundaries, and developer instructions for AI assistants working on `dfnix`.

---

## ⚠️ CRITICAL: Multi-Repository Architecture

**`dfnix` is NOT a monorepo for the forensic tools.**

`dfnix` is the **NixOS distribution configuration and integration layer** (`tylerstyle/dfnix`). The core forensic tools packaged into `dfnix` are maintained as **separate, independent Git projects** under `~/git/`:

| Repository | Path | Upstream Remote | Technology | Description |
| :--- | :--- | :--- | :--- | :--- |
| **`dfcore`** | `~/git/dfcore` | `git@github.com:tylerstyle/dfcore.git` | Rust library + CLIs | Shared safety core: device topology, protected-device registry (`/run/dfnix/protected.json`), hash-chained audit log (`/run/dfnix/audit.jsonl`). Sibling Cargo path dependency (`../dfcore`) of dfdisk, dfmount, dfnet, dfcollect and dfkit. |
| **`dfdisk`** | `~/git/dfdisk` | `git@github.com:tylerstyle/dfdisk.git` | Rust (ratatui / clap) | Forensic disk imaging, damaged media rescue (.E01 / raw), and hash verification. |
| **`dfmount`** | `~/git/dfmount` | `git@github.com:tylerstyle/dfmount.git` | Rust (ratatui) + Python/Bash | Forensic storage mounter (zero journal replay) & target unblocker. |
| **`dfnet`** | `~/git/dfnet` | `git@github.com:tylerstyle/dfnet.git` | Rust (ratatui / clap) + Bash | Network triage, MAC spoofing, Wi-Fi hotspot AP, share ingest, raw and authenticated streams (`dfnet stream`), capture (`dfnet pcap`), temporary SSH (`dfnet ssh`). |
| **`dflive`** | `~/git/dflive` | `git@github.com:tylerstyle/dflive.git` | Rust (clap), Linux + Windows | `dflive`: companion for running suspect systems (status, keys, memory, state, `send` to `dfnet stream`), static builds for the field kit. `dfstream`: the dfstream/1 protocol crate (path dependency of dfnet). `dfkit`: writes and verifies field-kit sticks. |
| **`dfcollect`** | `~/git/dfcollect` | `git@github.com:tylerstyle/dfcollect.git` | Rust (clap) | Logical acquisition: files, IMAP, Microsoft 365 mail and logs, Gmail, cloud (rclone), databases, provider deliveries; per-item hashes and a verifiable manifest. |
| **`dfnix`** | `~/git/dfnix` | `git@github.com:tylerstyle/dfnix.git` | Nix / Bash | Live bootable NixOS ISOs (standard & NVIDIA/CUDA), hardware write-blocking, desktop configs (Niri/XFCE). |

---

## 🚨 Golden Rules for AI Agents

### 1. Never modify forensic tools inside `dfnix`
If a user requests changes, bug fixes, or new features in **`dfnet`**, **`dfmount`**, **`dfdisk`**, **`dflive`**, **`dfcollect`** or **`dfcore`**:
- **Always work in the tool's standalone repository** at `~/git/<tool>` (e.g. `~/git/dfmount`, `~/git/dfnet`, `~/git/dfdisk`).
- **Implement and verify the change in the tool's repository** (`src/`, `Cargo.toml`, `scripts/`, `package.nix`, `flake.nix`).
- **Verify formatting, lints, tests, and advisories** in that repository (`cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test --locked`, `cargo audit --deny unsound`, `nix build .#default`).
- **Commit there.** Pushing and releasing follow the maintainer's sign-off. `dfnix` consumes the tools directly as flake inputs or delegates to their `package.nix`; no scripts or code are vendored in `dfnix`.

### 2. Integration & Local Packages in `dfnix`
- **External tool flake inputs:** `dfcore`, `dfdisk`, `dfmount`, `dfnet`, `dflive` (`dfkit` for the system + static/Windows `dflive` builds for `pkgs/fieldkit`), and `dfcollect` (`github:tylerstyle/<tool>`). Each tool's `dfcore` input follows `dfnix`'s, and `dfnet`'s `dflive` follows `dfnix`'s.
- **Local packages under `pkgs/`:** `dfinfo`, `dfnix-guide`, `dfnix-session-chooser`, `fieldkit`, `ltfs`, `libyal`, `uac`, `regripper`, `velociraptor`, `fuji`, `dwarf2json`, and `winpmem`.
- **Dual ISO variants:** `make iso` builds the standard free live ISO (`./result-iso`); `make iso-nvidia` builds the opt-in NVIDIA + CUDA live ISO (`./result-iso-nvidia`, isolated unfree software, no non-redistributable cuDNN). Both carry the `DFNIX_LIVE` volume label and fall back to XFCE / Safe Graphics when no GPU driver has a connected display.

### 3. Building & Testing Against Local Tool Repositories
- Release/push order (each pins the ones before it): `dfcore` -> `dflive` -> `dfdisk`/`dfmount` -> `dfnet` -> `dfcollect` -> `dfnix`.
- `make` targets use `flake.lock` by default (`LOCAL_TOOLS=0`), as does the flakeless `default.nix` (`flake-compat`). A tool change reaches `dfnix` by releasing it and running `nix flake update <tool>`.
- `LOCAL_TOOLS=1` passes `--override-input <repo> git+file://~/git/<repo>` (the **committed HEAD** of sibling repos) without touching `flake.lock`.
- Nix flake evaluation sees only git-tracked files (`git add -N` for new files). `/etc/dfnix-release` carries `DFNIX_REVISION=<git rev>` (or `<rev>-dirty`); while any input uses `--override-input`, Nix withholds the revision and stamps `unlocked-inputs` (development builds only, never for casework).

### 4. Forensic Safety & Hygiene Invariants (Do Not Break!)
- **Hardware Write Blocking:** Kernel parameters (`systemd.gpt_auto=0`, `systemd.targets.swap.enable=false`) and udev rules in `modules/hardware/write-blocking.nix` must keep evidence block devices write-blocked by default, matching parent block devices and partitions (`sd[a-z]*`, `nvme[0-9]*n[0-9]*`, `mmcblk[0-9]*`).
- **System Device Protection:** Live ISO mountpoints (`/iso`, `/sysroot`), root (`/`), `/boot`, `/nix`, and media labeled `DFNIX_LIVE` must never be unblocked or selected as target drives; if a device or any partition holds a system mount, all child partitions inherit system status (`parent_is_sys`).
- **Synthetic Test Data Only:** Tests, fixtures, docs, and screenshots must use invented data only (e.g. `192.0.2.x`, invented disk serials) — never real host data, real disk serials, real screen captures, or private environment details.

---

## 🧪 Verification Commands

### In `dfnix` (`~/git/dfnix`):
```bash
# Comprehensive flake eval, shellcheck, and flakeless instantiation
make check

# Core checks (append LOCAL_TOOLS=1 to test local sibling HEADs):
nix build .#checks.x86_64-linux.tool-smoke .#checks.x86_64-linux.fieldkit
make test-cftt        # CFTT write-blocking VM test (needs /dev/kvm)
make test-xways       # X-Ways launcher VM test (needs /dev/kvm)
make test-nvidia      # NVIDIA driver & CUDA lib check (no GPU needed)
make vm && ./scripts/run-vm.sh --vm --vnc   # Niri desktop VM (virgl + egl-headless)
```

### In Rust Tools (`dfcore`, `dflive`, `dfdisk`, `dfmount`, `dfnet`, `dfcollect`):
```bash
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test --locked
cargo audit --deny unsound
```

---

## Compact Instructions

When compacting this conversation, always preserve:
- Which repositories (`dfnix` vs. sibling tool repos) and flake inputs were touched
- Exact build/verification commands run (`make check`, `make test-cftt`, `LOCAL_TOOLS=1`, tool checks) and outcomes
- Any forensic safety invariants or boot/hardware quirks discovered
- Open TODOs and release/push order dependencies (`dfcore` -> `dflive` -> `dfdisk`/`dfmount` -> `dfnet` -> `dfcollect` -> `dfnix`)
