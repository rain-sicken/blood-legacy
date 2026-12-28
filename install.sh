#!/usr/bin/env bash
# install.sh — Install the blood-legacy CLI into ~/.local/bin/blood-legacy
set -euo pipefail
IFS=$'\n\t'
umask 022

readonly REPO="${BLOOD_LEGACY_REPO:-rain-sicken/blood-legacy}"
readonly REF="${BLOOD_LEGACY_REF:-cli-v0.1.0}"
readonly INSTALL_DIR="${BLOOD_LEGACY_BIN_DIR:-$HOME/.local/bin}"
readonly TARGET_PATH="$INSTALL_DIR/blood-legacy"
readonly SOURCE_URL="https://raw.githubusercontent.com/${REPO}/${REF}/bin/blood-legacy"

if [[ -z "${HOME:-}" || "$HOME" != /* ]]; then
  printf 'error: HOME must be set to an absolute path\n' >&2
  exit 1
fi

CLEANUP_DIRS=()
cleanup() {
  local rc=$?
  local d
  for d in "${CLEANUP_DIRS[@]}"; do
    if [[ -n "$d" && -d "$d" ]]; then
      rm -rf -- "$d"
    fi
  done
  exit "$rc"
}
trap cleanup EXIT INT TERM

if ! command -v curl >/dev/null 2>&1; then
  printf 'error: curl is required to install blood-legacy\n' >&2
  exit 1
fi

mkdir -p -- "$INSTALL_DIR"
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/blood-legacy-install.XXXXXX")"
CLEANUP_DIRS+=("$tmpdir")

printf 'Downloading blood-legacy (%s) from %s...\n' "$REF" "$SOURCE_URL"
curl --fail --show-error --location \
  --proto '=https' --proto-redir '=https' --tlsv1.2 \
  --silent --retry 3 --retry-connrefused \
  --connect-timeout 15 --max-time 120 \
  --output "$tmpdir/blood-legacy" -- "$SOURCE_URL"

first_line="$(head -n 1 -- "$tmpdir/blood-legacy")"
if [[ "$first_line" != '#!/usr/bin/env bash'* ]]; then
  printf 'error: downloaded file does not look like a valid blood-legacy script\n' >&2
  exit 1
fi

chmod 0755 "$tmpdir/blood-legacy"
mv -f -- "$tmpdir/blood-legacy" "$TARGET_PATH"

printf 'Installed blood-legacy to %s\n\n' "$TARGET_PATH"
printf 'Next steps:\n'
printf '  1. Add to your shell profile (~/.bashrc or ~/.zshrc):\n'
# shellcheck disable=SC2016
printf '       export PATH="$HOME/.local/bin:$HOME/.blood/bin:$PATH"\n'
printf '       export BLOOD_CPU=generic\n'
printf '  2. Run: blood-legacy doctor\n'
printf '  3. Run: blood-legacy update\n'
