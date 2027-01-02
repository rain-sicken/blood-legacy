# Changelog

All notable changes and fixes to `blood-legacy` (CLI, build scripts, packaging, and CI workflow) are documented in this file.

## 2027-01-02

### Fixed
- **CI release polling (`10f4469`)**: Paginate `gh api --paginate "repos/anomalyco/blood/releases?per_page=100"` in `.github/workflows/build-release.yml` so standalone sub-tool releases in `anomalyco/blood` (e.g. `bwc-v0.1.0`, `blood-tools-v0.3.0`) no longer push compiler `vX.Y.Z` tags past the previous `per_page=10` window and break the scheduled `check` job.

## 2026-12-29

### Fixed
- **ISA verification false positive (`a531c24`)**: Fix SSSE3 false positive on internal CPUID-gated SHA-NI helpers and pin `-march=x86-64`.

### Added
- **Arch Linux packaging (`770475d`)**: Add AUR `PKGBUILD`, `.SRCINFO`, and install script under `packaging/aur/`.

### Changed
- **Documentation (`91cb62b`)**: Clarify Windows and macOS platform status in `README.md`.

## 2026-12-28

### Fixed
- **Build script permissions (`2911d2f`)**: Restore executable bit on `scripts/build-generic.sh`.
- **Verification & std-store (`b3c09ae`)**: Restore `blood test` in `qemu64` smoke tests, preserve sysroot wrapper in `std-store`, and scan SSSE3/SSE4 instructions and runtime libraries.

### Added
- **Security & provenance (`c78e6bf`)**: Harden CLI and CI security, expand ISA/`qemu64` checks, add GitHub OIDC SLSA build provenance attestations, and fix `std-store` sealing.
- **Initial release (`89ae9c9`)**: Generic x86-64 `blood-legacy` toolchain manager (`install`, `update`, `list`, `use`, `rollback`, `doctor`) and automated GitHub Actions release builder.
