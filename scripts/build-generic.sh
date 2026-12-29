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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/blood-legacy-build.XXXXXX")"
CLEANUP_DIRS+=("$WORK")

mkdir -p -- "$WORK/bin" "$WORK/cc" "$WORK/home" "$WORK/tmp" "$WORK/stage" "$WORK/smoke"

printf '==> Staging minimal bootstrap workspace for Blood %s\n' "$VERSION"
sh "$SRC/tools/stage-bootstrap-ws.sh" "$WORK/src" "$SRC"

CLANG="$(command -v "${BLOOD_CLANG:-clang}")"
[[ -x "$CLANG" ]] || { printf 'error: clang not found (set BLOOD_CLANG)\n' >&2; exit 1; }

# Wrapper is intentionally NOT named clang* so Blood's non-LTO ld.bfd path is used cleanly.
# Standalone `-v` (with optional `--target`) is forwarded directly so Blood's default-config
# probe marks cc.trust as Verified, allowing std-store sealing to use this wrapper (and sysroot).
WRAPPER="$WORK/cc/b2cc-generic"

if [[ -n "$SYSROOT" ]]; then
  SYSROOT="$(cd -P -- "$SYSROOT" && pwd -P)"
  COMPAT_OBJ="$WORK/cc/linux-glibc228-compat.o"
  "$CLANG" --target=x86_64-unknown-linux-gnu --sysroot="$SYSROOT" --gcc-toolchain="$SYSROOT/usr" \
    -O2 -march=x86-64 -fPIC -fvisibility=hidden -fno-stack-protector -std=gnu11 \
    -c "$SRC/tools/linux-glibc228-compat.c" -o "$COMPAT_OBJ"
  cat > "$WRAPPER" <<EOF
#!/bin/sh
set -eu
probe_v=0; probe_only=1; skip_next=0; compile=0; shared=0
for a in "\$@"; do
  if [ "\$skip_next" = 1 ]; then skip_next=0; continue; fi
  case \$a in
    --version|-dumpmachine|-print-*|-###) exec "$CLANG" "\$@" ;;
    -v) probe_v=1 ;;
    --target=*) ;;
    --target|-target) skip_next=1 ;;
    -c|-S|-M|-MM|-E) compile=1; probe_only=0 ;;
    -shared) shared=1; probe_only=0 ;;
    *) probe_only=0 ;;
  esac
done
if [ "\$probe_v" = 1 ] && [ "\$probe_only" = 1 ]; then
  exec "$CLANG" "\$@"
fi
if [ "\$compile" = 1 ]; then
  exec "$CLANG" --sysroot="$SYSROOT" --gcc-toolchain="$SYSROOT/usr" -march=x86-64 -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 "\$@"
fi
n=\$#; i=0
while [ \$i -lt \$n ]; do
  a=\$1; shift
  case \$a in
    -fuse-ld=*|--ld-path=*|-Wl,--icf=safe|-Wl,--no-dependent-libraries|-Wl,--undefined-version|-Wl,-z,x86-64-v3) ;;
    *) set -- "\$@" "\$a" ;;
  esac
  i=\$((i+1))
done
if [ "\$shared" = 0 ]; then
  set -- "\$@" -Wl,--build-id=sha1
fi
exec "$CLANG" --sysroot="$SYSROOT" --gcc-toolchain="$SYSROOT/usr" -fuse-ld=bfd \
  -march=x86-64 -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 \
  -Wl,--wrap=posix_spawn_file_actions_addchdir_np \
  "\$@" "$COMPAT_OBJ" -Wl,-z,nopack-relative-relocs -ldl -lpthread
EOF
else
  cat > "$WRAPPER" <<EOF
#!/bin/sh
set -eu
probe_v=0; probe_only=1; skip_next=0; compile=0; shared=0
for a in "\$@"; do
  if [ "\$skip_next" = 1 ]; then skip_next=0; continue; fi
  case \$a in
    --version|-dumpmachine|-print-*|-###) exec "$CLANG" "\$@" ;;
    -v) probe_v=1 ;;
    --target=*) ;;
    --target|-target) skip_next=1 ;;
    -c|-S|-M|-MM|-E) compile=1; probe_only=0 ;;
    -shared) shared=1; probe_only=0 ;;
    *) probe_only=0 ;;
  esac
done
if [ "\$probe_v" = 1 ] && [ "\$probe_only" = 1 ]; then
  exec "$CLANG" "\$@"
fi
if [ "\$compile" = 1 ]; then
  exec "$CLANG" -march=x86-64 -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 "\$@"
fi
n=\$#; i=0
while [ \$i -lt \$n ]; do
  a=\$1; shift
  case \$a in
    -fuse-ld=*|--ld-path=*|-Wl,--icf=safe|-Wl,--no-dependent-libraries|-Wl,--undefined-version|-Wl,-z,x86-64-v3) ;;
    *) set -- "\$@" "\$a" ;;
  esac
  i=\$((i+1))
done
if [ "\$shared" = 0 ]; then
  set -- "\$@" -Wl,--build-id=sha1
fi
exec "$CLANG" -fuse-ld=bfd -march=x86-64 -mno-avx -mno-avx2 -mno-bmi -mno-bmi2 \
  "\$@" -Wl,-z,nopack-relative-relocs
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

check_elf_isa() {
  local target="$1"
  local label="$2"
  local notes dynamic hits

  notes="$(readelf -n "$target" 2>/dev/null || true)"
  if grep -Eqi 'x86-64-v[234]' <<< "$notes"; then
    printf 'error: %s declares x86-64-v2/v3/v4 in .note.gnu.property\n' "$label" >&2
    printf '%s\n' "$notes" >&2
    exit 1
  fi

  if [[ "$target" != *.a ]]; then
    dynamic="$(readelf -d "$target" 2>/dev/null || true)"
    if grep -q '(RELR)' <<< "$dynamic"; then
      printf 'error: DT_RELR relocation packing found in %s\n' "$label" >&2
      exit 1
    fi
  fi

  # Scan all disassembled mnemonics:
  # - Always reject AVX/AVX2/FMA/F16C/AVX-512 (v*), BMI1 (excl. baseline-safe rep bsf/tzcnt),
  #   BMI2, lzcnt, popcnt, movbe, and SSE4.2 everywhere.
  # - Reject SSSE3 and SSE4.1 (excl. SSE2 reg-reg pextrw) everywhere except inside Blood's
  #   explicitly CPUID-gated crypto dispatch helpers (__blood_*_shani / __blood_aes* / __blood_pclmul* / __blood_crc32*).
  hits="$(objdump -d --no-show-raw-insn "$target" | awk '
    BEGIN {
      split("andn bextr blsi blsmsk blsr bzhi mulx pdep pext rorx sarx shlx shrx " \
            "lzcnt popcnt movbe crc32 " \
            "pcmpestri pcmpestrm pcmpistri pcmpistrm pcmpgtq", always_arr, " ")
      for (i in always_arr) always_ban[always_arr[i]] = 1

      split("pshufb palignr phaddw phaddd phaddsw pmaddubsw phsubw phsubd phsubsw " \
            "psignb psignw psignd pmulhrsw pabsb pabsw pabsd " \
            "pblendvb blendvps blendvpd ptest " \
            "pmovsxbw pmovsxbd pmovsxbq pmovsxwd pmovsxwq pmovsxdq " \
            "pmuldq pcmpeqq movntdqa packusdw " \
            "pmovzxbw pmovzxbd pmovzxbq pmovzxwd pmovzxwq pmovzxdq " \
            "pminsb pminsd pminuw pminud pmaxsb pmaxsd pmaxuw pmaxud " \
            "pmulld phminposuw roundps roundpd roundss roundsd " \
            "blendps blendpd pblendw pextrb pextrd pextrq " \
            "extractps insertps pinsrb pinsrd pinsrq dpps dppd mpsadbw", sse_arr, " ")
      for (i in sse_arr) sse_ban[sse_arr[i]] = 1

      split("lock rep repz repe repnz repne data16 rex rex.W rex.R rex.X rex.B " \
            "rex.WR rex.WB rex.RX rex.XB rex.RXB rex.WRX rex.WRB rex.WXB rex.WRXB " \
            "notrack bnd cs ds es fs gs ss", pref, " ")
      for (i in pref) is_pref[pref[i]] = 1
      cur_fn = ""
    }
    /^[0-9a-fA-F]+ <[^>]+>:/ {
      cur_fn = $0
      sub(/^[^<]*</, "", cur_fn)
      sub(/>:.*$/, "", cur_fn)
      next
    }
    /\t/ {
      idx = index($0, "\t")
      rhs = substr($0, idx + 1)
      n = split(rhs, tok, /[[:space:]]+/)
      k = 1
      while (k <= n && (tok[k] == "" || (tok[k] in is_pref))) k++
      if (k > n) next
      m = tok[k]
      if ((m ~ /^v[a-z][a-z0-9]*$/ && m != "verr" && m != "verw") || (m in always_ban)) {
        print cur_fn ": " $0
        hits++
        if (hits >= 20) exit
      } else if (m in sse_ban) {
        if (cur_fn != ".text" && cur_fn !~ /^__blood_(sha1|sha256)_shani(\.llvm\.[0-9]+)?$/ && cur_fn !~ /^__blood_(aes|pclmul|crc32)/) {
          print cur_fn ": " $0
          hits++
          if (hits >= 20) exit
        }
      }
    }
  ')"
  if [[ -n "$hits" ]]; then
    printf 'error: post-baseline instructions detected in %s:\n%s\n' "$label" "$hits" >&2
    exit 1
  fi
}

printf '==> Verifying ELF ISA floor on compiler binary and std-store runtime libraries\n'
# Check unstripped compiler binary (identical .text to stripped stage/blood, with symbols for CPUID-gated helper check)
# plus stripped stage/blood notes and dynamic section.
check_elf_isa "$WORK/bin/blood" "blood (unstripped)"
stage_notes="$(readelf -n "$WORK/stage/blood" 2>/dev/null || true)"
if grep -Eqi 'x86-64-v[234]' <<< "$stage_notes"; then
  printf 'error: stripped stage/blood declares x86-64-v2/v3/v4 in .note.gnu.property\n' >&2
  exit 1
fi
stage_dyn="$(readelf -d "$WORK/stage/blood" 2>/dev/null || true)"
if grep -q '(RELR)' <<< "$stage_dyn"; then
  printf 'error: DT_RELR relocation packing found in stripped stage/blood\n' >&2
  exit 1
fi

rt_count=0
while IFS= read -r -d '' rt_file; do
  rt_count=$((rt_count + 1))
  check_elf_isa "$rt_file" "${rt_file#"$WORK/stage/"}"
done < <(find "$WORK/stage/std-store" -type f \( -name '*.so' -o -name '*.a' \) -print0 | sort -z)

if [[ "$rt_count" -eq 0 ]]; then
  printf 'error: no runtime .so/.a libraries found in %s/stage/std-store\n' "$WORK" >&2
  exit 1
fi
printf 'Verified %d std-store runtime/std library archives cleanly.\n' "$rt_count"

printf '==> Max GLIBC symbol versions required:\n'
readelf -V "$WORK/stage/blood" | grep -oE 'GLIBC_[0-9.]+' | sort -Vu | tail -n 5 || true

run_target() {
  if command -v qemu-x86_64 >/dev/null 2>&1; then
    qemu-x86_64 -cpu qemu64 "$@"
  else
    "$@"
  fi
}

if command -v qemu-x86_64 >/dev/null 2>&1; then
  printf '==> Running end-to-end smoke test under qemu-x86_64 -cpu qemu64 (baseline x86-64)\n'
else
  printf '==> Running end-to-end smoke test (qemu-x86_64 not installed; running natively)\n'
fi

(
  unset BLOOD_STD_STORE
  export BLOOD_CPU=generic
  export BLOOD_CC="$CLANG"
  export BLOOD_CACHE_DIR="$WORK/smoke-cache"

  run_target "$WORK/stage/blood" --version
  run_target "$WORK/stage/blood" new "$WORK/smoke/hello"
  cd -- "$WORK/smoke/hello"
  run_target "$WORK/stage/blood" check
  run_target "$WORK/stage/blood" test
  run_target "$WORK/stage/blood" build -o "$WORK/smoke/hello-bin"
  smoke_out="$(run_target "$WORK/smoke/hello-bin")"
  printf 'smoke build output: %s\n' "$smoke_out"
  [[ -n "$smoke_out" ]] || { printf 'error: smoke binary produced empty stdout\n' >&2; exit 1; }
  run_out="$(run_target "$WORK/stage/blood" run)"
  printf 'smoke run output: %s\n' "$run_out"
  [[ -n "$run_out" ]] || { printf 'error: blood run produced empty stdout\n' >&2; exit 1; }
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
