# blood-legacy

Generic `x86-64` Linux builds and safe version manager for [`anomalyco/blood`](https://github.com/anomalyco/blood) — built for older CPUs without AVX2/BMI2.

> [!NOTE]
> **AI Disclosure:** This project was built using **Gemini Neon** and directed by **@rain-sicken**.

## Why this exists

Official `anomalyco/blood` Linux `x86-64` release binaries target `x86-64-v3` (AVX2 + BMI2; Intel Haswell / AMD Zen or newer). On older `x86-64` CPUs, running the official binary fails immediately with:

```text
CPU ISA level is lower than required
```

Even if you compile a working generic build yourself, running the built-in `blood update` command overwrites it with the incompatible `x86-64-v3` release binary. `blood-legacy` automatically tracks upstream releases, compiles `BLOOD_CPU=generic` binaries with a matching sealed `std-store`, verifies them end-to-end against a baseline `x86-64` CPU model, attaches GitHub SLSA build provenance attestations, and provides a safe CLI to install, update, and roll back versions without risking a broken toolchain.

## Quick install

Download and inspect the pinned `cli-v0.1.0` installer before running it:

```sh
curl -fsSL https://raw.githubusercontent.com/rain-sicken/blood-legacy/cli-v0.1.0/install.sh -o install.sh
less install.sh
bash install.sh
```

Make sure `~/.local/bin` and `~/.blood/bin` are in your `PATH`, and set `BLOOD_CPU=generic` (or `native`) in your shell profile (`~/.bashrc`, `~/.zshrc`, etc.) so **programs you compile with Blood** also run on your CPU without AVX2:

```sh
export PATH="$HOME/.local/bin:$HOME/.blood/bin:$PATH"

# Safe across all x86-64 CPUs (no AVX2/BMI2 required)
export BLOOD_CPU=generic

# Or tune strictly for the machine compiling the binary
# export BLOOD_CPU=native
```

Reload your shell profile (for example, `source ~/.bashrc`) after editing it.

### Arch Linux (PKGBUILD)

A tested Arch Linux `PKGBUILD` is included under [`packaging/aur/`](packaging/aur/) (ready for AUR upload once AUR registration reopens):

```sh
git clone https://github.com/rain-sicken/blood-legacy.git
cd blood-legacy/packaging/aur
makepkg -si
```

## Usage

```sh
# Check CPU flags, active Blood version, Clang, and BLOOD_CPU env var
blood-legacy doctor

# Download, verify, smoke-test, and install the latest generic release
blood-legacy update

# Require GitHub SLSA build provenance verification (requires authenticated `gh`)
blood-legacy update --require-attestation

# Install a specific release version
blood-legacy install v0.0.25

# List locally installed toolchains in ~/.blood/toolchains
blood-legacy list

# Switch to an already-installed version
blood-legacy use v0.0.25

# Roll back to the previous active version
blood-legacy rollback
```

Every `update` and `install` verifies the release archive against `SHA256SUMS.txt`, verifies the GitHub build provenance attestation when `gh` is installed and authenticated (or enforces it with `--require-attestation`), validates archive entries before extraction, stages the toolchain into a temporary directory, and runs `blood --version`, `blood new`, `blood check`, and `blood run` **before** atomically flipping `~/.blood/default`.

Avoid running `blood update` directly on non-AVX2 CPUs, as it pulls the official `x86-64-v3` binary from upstream.

## Security & verification

Every release tarball and `SHA256SUMS.txt` is signed with a GitHub OIDC SLSA build provenance attestation generated directly by GitHub Actions (`actions/attest-build-provenance`). SHA-256 checksums detect download corruption; build provenance attestations prove the artifact was built by this repository's workflow without tampering.

To verify a downloaded tarball manually with the GitHub CLI:

```sh
gh attestation verify blood-0.0.25-linux-x86_64-generic.tar.gz --repo rain-sicken/blood-legacy
```

## Building from source / self-hosting

> [!IMPORTANT]
> Building Blood from source with `scripts/build-generic.sh` **requires an `x86-64-v3` (AVX2/BMI2) host** (such as a newer PC, a GitHub Actions runner, or a cloud VM) because upstream Blood's bootstrap seed binary targets `x86-64-v3`. Once compiled on an `x86-64-v3` host, the resulting tarball is self-contained and runs on baseline `x86-64` CPUs without AVX2/BMI2.
>
> If you only have a legacy CPU, install the prebuilt generic releases via `blood-legacy` (or trigger the GitHub Actions workflow on your own fork).

On an `x86-64-v3` Linux host with Clang 16+ installed:

```sh
git clone https://github.com/rain-sicken/blood-legacy.git
cd blood-legacy
./scripts/build-generic.sh <path-to-blood-source> <path-to-seed-blood-bin> ./dist
```

Optional 4th argument: pass an AlmaLinux 8 glibc 2.28 sysroot directory to target older GLIBC systems (matching upstream's glibc 2.27 floor).

## Automated updates

A GitHub Actions workflow runs every **6 hours** on public `ubuntu-24.04` runners to:

1. Poll `anomalyco/blood` for new stable release tags (`vX.Y.Z`).
2. Download and SHA-256-verify the official upstream seed binary.
3. Build the compiler with `BLOOD_CPU=generic`, strip it, and seal the matching `std-store`.
4. Verify no `x86-64-v2/v3/v4` ELF property note, post-baseline instructions (SSSE3/SSE4/AVX/AVX2/FMA/BMI1/BMI2), or `DT_RELR` exist in either `blood` or its `std-store` runtime/std libraries, and run an end-to-end smoke test (`--version`, `new`, `check`, `test`, `build`, execute output, `run`) under `qemu-x86_64 -cpu qemu64`.
5. Sign SLSA build provenance attestations and publish `blood-<version>-linux-x86_64-generic.tar.gz` and `SHA256SUMS.txt` under **Releases** only if every check passes.

**Note:** GitHub automatically disables scheduled workflows in public repositories after **60 days** without repository commits. If automated polling pauses, re-enable it in the repository's **Actions** tab or trigger **Build Generic Blood Release** manually via `workflow_dispatch`.

## Tested hardware

Verified with Blood `v0.0.25` (`BLOOD_CPU=generic`) on:

- **CPU:** `AMD A8-6500B APU with Radeon(tm) HD Graphics` (4 cores; supports `sse4_2`, `avx`, `bmi1`, `f16c`, `fma`, `popcnt`; lacks `avx2` and `bmi2`)
- **OS:** Arch Linux `x86-64`
- **RAM:** 3.6 GiB
- **Compiler:** Clang 23.1.7

| Command | Wall time |
| --- | ---: |
| `blood new` | `0.003s` |
| `blood check` (cold) | `1.415s` |
| `blood check` (warm) | `0.009s` |
| `blood test` | `3.162s` |
| `blood run` | `1.687s` |

## Limitations

- **Unofficial project:** Community-maintained and not affiliated with or endorsed by Anomaly.
- **Pre-alpha upstream:** Blood is early pre-alpha software with no backward-compatibility guarantees before `1.0`. Upstream bootstrap or build script changes may occasionally require a CI fix before a new tag publishes.
- **Unaudited crypto/TLS:** Blood's cryptography and TLS packages are unaudited — **do not use in production**.
- **Platform scope:** Linux `x86-64` only. Official Windows `x86-64` compiler releases were already pinned to baseline `x86-64` upstream ([`anomalyco/blood#3519`](https://github.com/anomalyco/blood/pull/3519))—Windows users on older CPUs only need `BLOOD_CPU=generic` for compiled output—and Apple Silicon macOS (`arm64`) is unaffected.
- **Source builds need AVX2:** Compiling from source via `scripts/build-generic.sh` requires an `x86-64-v3` (AVX2/BMI2) host because upstream's bootstrap binary requires `x86-64-v3`. Legacy CPUs should consume the prebuilt generic releases (or build via GitHub Actions).
- **No `blood-dev`:** Only the `blood` compiler and its matching `std-store` are packaged.
- **Performance trade-off:** Generic `x86-64` builds disable AVX2/BMI2 SIMD optimizations and will be slower than native `x86-64-v3` builds on newer CPUs.
- **GLIBC floor:** Prebuilt CI releases are linked on `ubuntu-24.04` (GLIBC `2.39`), which covers Arch Linux, Ubuntu 24.04+, Debian 13+, and Fedora 40+. On older distros (such as Ubuntu 22.04 or Debian 12), build on an AVX2 host with `./scripts/build-generic.sh` using a glibc 2.28 sysroot.

## License

MIT — see [LICENSE](LICENSE).
