#!/usr/bin/env bash
# Check a packaged DSO, and optionally the curl configuration from the same build.
set -euo pipefail
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
bin=${OHOS_LLVM_HOME:-${OHOS_NDK_HOME:?Set OHOS_NDK_HOME}/llvm}/bin
lib=${1:-$root/output/OpenHarmony/arm64-v8a/libcurl.so}
fail() { echo "error: $lib: $*" >&2; exit 1; }

header=$("$bin/llvm-readelf" -h -d -l -W "$lib")
for field in 'Class: +ELF64' 'Data: .*little endian' 'Type: +DYN' 'Machine: +AArch64' 'SONAME.*\[libcurl\.so\]'; do
  grep -Eq "$field" <<< "$header" || fail "unexpected ELF header (expected $field)"
done
needed=$(awk '/\(NEEDED\)/ { print $NF }' <<< "$header")
[[ $needed == '[libc.so]' ]] || fail "expected only libc.so; found $needed"
if grep -Eq '\((RPATH|RUNPATH|TEXTREL)\)' <<< "$header"; then
  fail 'unexpected loader search path or text relocations'
fi
alignments=$(awk '$1 == "LOAD" { print $NF }' <<< "$header")
[[ -n $alignments ]] || fail 'no LOAD segments'
for alignment in $alignments; do
  ((alignment >= 16384)) || fail "LOAD alignment $alignment is below 16 KiB"
done

# Compare the full surface in both directions, not just a sample of bridge functions.
expected=$(sed -nE 's/^[[:space:]]*(curl_[[:alnum:]_]+);[[:space:]]*$/\1/p' "$root/bridge/exports.map" | sort)
actual=$("$bin/llvm-nm" -D --defined-only --format=just-symbols "$lib" | sort)
[[ -n $expected ]] || fail 'empty export map'
diff -u <(echo "$expected") <(echo "$actual") || fail 'exports differ from bridge/exports.map'

if [[ $# -eq 2 ]]; then
  for feature in USE_OPENSSL USE_NGHTTP2 USE_NGHTTP3 USE_NGTCP2 HAVE_LIBZ USE_RESOLV_THREADED; do
    grep -qx "#define $feature 1" "$2" || fail "missing $feature"
  done
  grep -Fxq '#define CURL_CA_PATH "/etc/security/certificates"' "$2" || fail 'unexpected CA path'
  if grep -q '^#define CURL_CA_BUNDLE ' "$2"; then
    fail 'unexpected CA bundle override'
  fi
fi
echo "PASS: $lib (AArch64, libc.so, 16 KiB alignment, $(wc -l <<< "$actual") exports)"
