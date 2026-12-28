#!/usr/bin/env bash
# scripts/build-generic.sh — Build a generic x86-64 (no AVX2/BMI2) Blood compiler + sealed std-store
# Usage: ./scripts/build-generic.sh <src-dir> <seed-blood-bin> <out-dir> [almalinux8-sysroot]
set -euo pipefail
IFS=$'\n\t'
LC_ALL=C
TZ=UTC
export LC_ALL TZ

if [[ $# -lt 3 || $# -gt 4 ]]; then
  printf 'usage: %s <src-dir> <seed-blood-bin> <out-dir> [almalinux8-sysroot]\n' "$0" >&2
  exit 2
fi

SRC="$(cd -P -- "$1" && pwd -P)"
SEED="$(readlink -f -- "$2")"
mkdir -p -- "$3"
OUT="$(cd -P -- "$3" && pwd -P)"
SYSROOT="${4:-}"

[[ -x "$SEED" ]] || { printf 'error: seed binary not executable: %s\n' "$SEED" >&2; exit 1; }
[[ -f "$SRC/tools/stage-bootstrap-ws.sh" ]] || { printf 'error: missing tools/stage-bootstrap-ws.sh in %s\n' "$SRC" >&2; exit 1; }
[[ -f "$SRC/compiler/ir/version.blood" ]] || { printf 'error: missing compiler/ir/version.blood in %s\n' "$SRC" >&2; exit 1; }

VERSION="$(awk '
  $1=="pub" && $2=="const" && $3=="BLOOD_VERSION_MAJOR:" { sub(/u16$/,"",$6); maj=$6 }
  $1=="pub" && $2=="const" && $3=="BLOOD_VERSION_MINOR:" { sub(/u16$/,"",$6); min=$6 }
  $1=="pub" && $2=="const" && $3=="BLOOD_VERSION_PATCH:" { sub(/u16$/,"",$6); pat=$6 }
  END { if (maj==""||min==""||pat=="") exit 1; print maj"."min"."pat }
' "$SRC/compiler/ir/version.blood")"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  printf 'error: parsed invalid version: %s\n' "$VERSION" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/blood-legacy-build.XXXXXX")"
cleanup() {
  local rc=$?
  if [[ -n "${WORK:-}" && -d "$WORK" ]]; then
    rm -rf -- "$WORK"
  fi
  exit "$rc"
}
trap cleanup EXIT INT TERM

mkdir -p -- "$WORK/bin" "$WORK/cc" "$WORK/home" "$WORK/tmp" "$WORK/stage" "$WORK/smoke"

printf '==> Staging minimal bootstrap workspace for Blood %s\n' "$VERSION"
sh "$SRC/tools/stage-bootstrap-ws.sh" "$WORK/src" "$SRC"

CLANG="$(command -v "${BLOOD_CLANG:-clang}")"
[[ -x "$CLANG" ]] || { printf 'error: clang not found (set BLOOD_CLANG)\n' >&2; exit 1; }

# Wrapper is intentionally NOT named clang* so Blood's non-LTO ld.bfd path is used cleanly.
WRAPPER="$WORK/cc/b2cc-generic"

if [[ -n "$SYSROOT" ]]; then
  SYSROOT="$(cd -P -- "$SYSROOT" && pwd -P)"
  COMPAT_OBJ="$WORK/cc/linux-glibc228-compat.o"
  "$CLANG" --target=x86_64-unknown-linux-gnu --sysroot="$SYSROOT" --gcc-toolchain="$SYSROOT/usr" \
    -O2 -fPIC -fvisibility=hidden -fno-stack-protector -std=gnu11 \
    -c "$SRC/tools/linux-glibc228-compat.c" -o "$COMPAT_OBJ"
  cat > "$WRAPPER" <<EOF
#!/bin/sh
set -eu
for a in "\$@"; do
  case \$a in
    --version|-dumpmachine|-print-*|-###) exec "$CLANG" "\$@" ;;
    -c|-S|-M|-MM|-E) exec "$CLANG" --sysroot="$SYSROOT" --gcc-toolchain="$SYSROOT/usr" -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 "\$@" ;;
  esac
done
n=\$#; i=0
while [ \$i -lt \$n ]; do
  a=\$1; shift
  case \$a in
    -fuse-ld=*|--ld-path=*|-Wl,--icf=safe|-Wl,--no-dependent-libraries|-Wl,--undefined-version|-Wl,-z,x86-64-v3) ;;
    *) set -- "\$@" "\$a" ;;
  esac
  i=\$((i+1))
done
exec "$CLANG" --sysroot="$SYSROOT" --gcc-toolchain="$SYSROOT/usr" -fuse-ld=bfd \
  -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 \
  -Wl,--wrap=posix_spawn_file_actions_addchdir_np \
  "\$@" "$COMPAT_OBJ" -Wl,-z,nopack-relative-relocs -Wl,--build-id=sha1 -ldl -lpthread
EOF
else
  cat > "$WRAPPER" <<EOF
#!/bin/sh
set -eu
for a in "\$@"; do
  case \$a in
    --version|-dumpmachine|-print-*|-###) exec "$CLANG" "\$@" ;;
    -c|-S|-M|-MM|-E) exec "$CLANG" -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 "\$@" ;;
  esac
done
n=\$#; i=0
while [ \$i -lt \$n ]; do
  a=\$1; shift
  case \$a in
    -fuse-ld=*|--ld-path=*|-Wl,--icf=safe|-Wl,--no-dependent-libraries|-Wl,--undefined-version|-Wl,-z,x86-64-v3) ;;
    *) set -- "\$@" "\$a" ;;
  esac
  i=\$((i+1))
done
exec "$CLANG" -fuse-ld=bfd -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 \
  "\$@" -Wl,-z,nopack-relative-relocs -Wl,--build-id=sha1
EOF
fi
chmod 0755 "$WRAPPER"

unset BLOOD_LTO BLOOD_PGO_GENERATE BLOOD_PGO_USE BLOOD_DB B2_CPU B2_LTO B2_CC || true
export HOME="$WORK/home"
export TMPDIR="$WORK/tmp"
export BLOOD_CPU=generic
export BLOOD_NO_LTO=1
export BLOOD_OBJ_CACHE=0
export BLOOD_STD_STORE=0
export BLOOD_CALLS=off
export BLOOD_NO_RELR=1
export BLOOD_DIRECT_LD=0
export BLOOD_JOBS="${BLOOD_JOBS:-2}"
export BLOOD_CC="$WRAPPER"

printf '==> Building Blood %s compiler (BLOOD_CPU=generic, BLOOD_JOBS=%s)\n' "$VERSION" "$BLOOD_JOBS"
(cd -- "$WORK/src" && "$SEED" --db "$WORK/db" build blood.drive.main -o "$WORK/bin/blood")

printf '==> Stripping binary before sealing std-store\n'
cp -- "$WORK/bin/blood" "$WORK/stage/blood"
chmod 0755 "$WORK/stage/blood"
strip --strip-all "$WORK/stage/blood"

printf '==> Building matching sealed std-store\n'
(cd -- "$WORK/src" && "$WORK/stage/blood" --db "$WORK/std-db" build --std-store "$WORK/stage/std-store")
test -s "$WORK/stage/std-store/sysroot.k2"
if [[ -n "$(find "$WORK/stage/std-store" \( -name '.blood-tmp-*' -o -name '*.pdb' \))" ]]; then
  printf 'error: unexpected temporary/debug files found in std-store\n' >&2
  exit 1
fi

printf '==> Verifying ELF ISA floor (no x86-64-v3, no AVX2/BMI2, no DT_RELR)\n'
readelf -n "$WORK/stage/blood" > "$WORK/notes.txt"
if grep -qi 'x86-64-v3' "$WORK/notes.txt"; then
  printf 'error: binary declares x86-64-v3 in .note.gnu.property\n' >&2
  cat "$WORK/notes.txt" >&2
  exit 1
fi

objdump -d "$WORK/stage/blood" > "$WORK/disasm.txt"
if grep -Eq '\b(vmovdqa|vmovdqu|vpxor|vpadd|vzeroupper|vfmadd|bzhi|pext|pdep|mulx|rorx|sarx|shlx|shrx)\b' "$WORK/disasm.txt"; then
  printf 'error: AVX2/BMI2 instructions detected in %s/stage/blood\n' "$WORK" >&2
  exit 1
fi
rm -f -- "$WORK/disasm.txt"

readelf -d "$WORK/stage/blood" > "$WORK/dynamic.txt"
if grep -q '(RELR)' "$WORK/dynamic.txt"; then
  printf 'error: DT_RELR relocation packing found in binary\n' >&2
  exit 1
fi

printf '==> Max GLIBC symbol versions required:\n'
readelf -V "$WORK/stage/blood" | grep -oE 'GLIBC_[0-9.]+' | sort -Vu | tail -n 5 || true

if command -v qemu-x86_64 >/dev/null 2>&1; then
  printf '==> Booting under qemu-x86_64 -cpu qemu64 (baseline x86-64)\n'
  qemu-x86_64 -cpu qemu64 "$WORK/stage/blood" --version
fi

printf '==> Running end-to-end smoke test (new / check / test / run)\n'
(
  unset BLOOD_STD_STORE
  export BLOOD_CPU=generic
  export BLOOD_CACHE_DIR="$WORK/smoke-cache"
  "$WORK/stage/blood" new "$WORK/smoke/hello"
  cd -- "$WORK/smoke/hello"
  "$WORK/stage/blood" check
  "$WORK/stage/blood" test
  "$WORK/stage/blood" run
)

for doc in LICENSE README.md THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
  if [[ -f "$SRC/$doc" ]]; then
    cp -- "$SRC/$doc" "$WORK/stage/"
  fi
done

ARCHIVE="blood-${VERSION}-linux-x86_64-generic.tar.gz"
printf '==> Packaging %s\n' "$ARCHIVE"
tar -C "$WORK/stage" --sort=name --owner=0 --group=0 --numeric-owner \
  -czf "$OUT/$ARCHIVE" .
(cd -- "$OUT" && sha256sum -- "$ARCHIVE" > SHA256SUMS.txt && sha256sum -c --strict -- SHA256SUMS.txt)

printf 'DONE: %s/%s\n' "$OUT" "$ARCHIVE"
