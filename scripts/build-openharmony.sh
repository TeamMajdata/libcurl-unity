#!/usr/bin/env bash
# Cross-compile the Unity HTTP stack for OpenHarmony arm64-v8a.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
build="$root/build/ohos-arm64"
prefix="$build/stage/usr"
triple=aarch64-linux-ohos
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)

fail() { echo "error: $*" >&2; exit 1; }
while (($#)); do
  case "$1" in
    --jobs) [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || fail 'expected --jobs N (N > 0)'; jobs=$2; shift 2 ;;
    -h|--help) echo "Usage: OHOS_NDK_HOME=/path/to/native [OHOS_LLVM_HOME=/path/to/llvm] $0 [--jobs N]"; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done

ndk=${OHOS_NDK_HOME:?Set OHOS_NDK_HOME to the SDK native directory}
[[ -d "$ndk/sysroot/usr/lib/$triple" ]] || fail "missing $triple sysroot in $ndk"
ndk=$(cd "$ndk" && pwd)
bin=$(cd "${OHOS_LLVM_HOME:-$ndk/llvm}/bin" && pwd)
[[ $root$ndk$bin != *[[:space:]]* ]] || fail 'use source and toolchain paths without whitespace'
for tool in clang clang++ ld.lld llvm-ar llvm-ranlib llvm-nm llvm-readelf; do
  [[ -x "$bin/$tool" ]] || fail "missing $bin/$tool"
done
for file in openssl/Configure zlib/CMakeLists.txt nghttp2/CMakeLists.txt \
            nghttp3/lib/sfparse/sfparse.c ngtcp2/CMakeLists.txt curl/CMakeLists.txt; do
  [[ -f "$root/deps/$file" ]] || fail "missing deps/$file; run git submodule update --init --recursive"
done

# Never reuse a CMake cache or a dependency from another SDK.
rm -rf "$build"
mkdir -p "$build/openssl" "$prefix"
export PATH="$bin:$PATH"
unset CROSS_COMPILE
export CC="$bin/clang" CXX="$bin/clang++" AR="$bin/llvm-ar" RANLIB="$bin/llvm-ranlib"
flags=("--target=$triple" "--sysroot=$ndk/sysroot" -D__MUSL__ -fPIC "-ffile-prefix-map=$root=.")
link=(-fuse-ld=lld "-L$ndk/llvm/lib/$triple")
if [[ -n ${OHOS_LLVM_HOME:-} ]]; then
  # A host LLVM needs its own builtin headers but the NDK's target compiler-rt.
  runtimes=("$ndk"/llvm/lib/clang/*/lib/"$triple")
  [[ ${#runtimes[@]} == 1 && -f ${runtimes[0]}/libclang_rt.builtins.a ]] || fail 'expected one NDK compiler-rt directory'
  mkdir -p "$build/resource/lib"
  ln -s "$("$CC" -print-resource-dir)/include" "$build/resource/include"
  ln -s "${runtimes[0]}" "$build/resource/lib/$triple"
  flags+=("-resource-dir=$build/resource")
fi
# A relative response file keeps host paths out of OpenSSL's embedded compiler string.
printf '"%s"\n' "${flags[@]}" > "$build/target.rsp"
export CFLAGS="@$build/target.rsp" LDFLAGS="${link[*]}"
export CXXFLAGS="$CFLAGS -stdlib++-isystem $ndk/llvm/include/libcxx-ohos/include/c++/v1"
# Keep host pkg-config files out of cross-compilation checks.
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" PKG_CONFIG_PATH=''

build_cmake() {
  local name=$1
  shift
  cmake -S "$root/deps/$name" -B "$build/$name" -G Ninja \
    -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
    -DCMAKE_SYSROOT="$ndk/sysroot" -DCMAKE_AR="$AR" -DCMAKE_RANLIB="$RANLIB" \
    -DCMAKE_FIND_ROOT_PATH="$prefix" -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
    -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON "$@"
  cmake --build "$build/$name" -j "$jobs"
  cmake --install "$build/$name"
}

(
  cd "$build/openssl"
  CC=clang CFLAGS=@../target.rsp perl "$root/deps/openssl/Configure" linux-aarch64 --prefix=/usr --libdir=lib \
    --openssldir=/etc/ssl no-shared no-tests no-apps no-module no-dso -O2
  make -j"$jobs"
  make DESTDIR="$build/stage" install_sw
)
build_cmake zlib -DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF
build_cmake nghttp2 -DENABLE_LIB_ONLY=ON -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_TESTING=OFF
build_cmake nghttp3 -DENABLE_LIB_ONLY=ON -DENABLE_SHARED_LIB=OFF -DENABLE_STATIC_LIB=ON -DBUILD_TESTING=OFF
build_cmake ngtcp2 -DENABLE_LIB_ONLY=ON -DENABLE_SHARED_LIB=OFF -DENABLE_STATIC_LIB=ON -DBUILD_TESTING=OFF \
  -DENABLE_OPENSSL=ON -DOPENSSL_ROOT_DIR="$prefix"

build_cmake curl -DBUILD_CURL_EXE=OFF -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
  -DBUILD_STATIC_LIBS=ON -DHTTP_ONLY=ON -DCURL_USE_PKGCONFIG=OFF -DCURL_USE_LIBPSL=OFF \
  -DCURL_USE_LIBSSH2=OFF -DUSE_LIBIDN2=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF \
  -DCURL_USE_OPENSSL=ON -DOPENSSL_ROOT_DIR="$prefix" -DCURL_ZLIB=ON \
  -DUSE_NGHTTP2=ON -DUSE_NGTCP2=ON -DENABLE_THREADED_RESOLVER=ON \
  -DCURL_CA_BUNDLE=none -DCURL_CA_PATH=/etc/security/certificates

# Link the bridge and all dependencies into one DSO. Keep OpenSSL and QUIC private.
lib="$prefix/lib"
"$CC" "${flags[@]}" "${link[@]}" -O2 -shared -Wl,--strip-all -o "$build/libcurl.so" \
  -I"$prefix/include" "$root/bridge/curl_unity_bridge.c" \
  -Wl,-soname,libcurl.so,-z,defs,-z,max-page-size=16384,-Bsymbolic-functions \
  -Wl,--version-script="$root/bridge/exports.map" \
  -Wl,--whole-archive "$lib/libcurl.a" -Wl,--no-whole-archive \
  "$lib/libnghttp2.a" "$lib/libnghttp3.a" "$lib/libngtcp2_crypto_ossl.a" "$lib/libngtcp2.a" \
  "$lib/libssl.a" "$lib/libcrypto.a" "$lib/libz.a" -lm -ldl -pthread

bash "$root/scripts/verify-openharmony.sh" "$build/libcurl.so" "$build/curl/lib/curl_config.h"

# Keep the notices with the distributable, including the static compiler runtime.
{
  for notice in curl/COPYING openssl/LICENSE.txt nghttp2/COPYING nghttp3/COPYING \
                nghttp3/lib/sfparse/COPYING ngtcp2/COPYING zlib/LICENSE; do
    printf -- '--- %s ---\n' "$notice"
    cat "$root/deps/$notice"
    printf '\n'
  done
  echo '--- OpenHarmony NDK llvm/NOTICE ---'
  cat "$ndk/llvm/NOTICE"
} | sed 's/[[:space:]]*$//' > "$build/ThirdPartyNotices.txt"

out="$root/output/OpenHarmony/arm64-v8a"
mkdir -p "$out"
cp "$build/libcurl.so" "$build/ThirdPartyNotices.txt" "$out/"
echo "Built $out/libcurl.so"
