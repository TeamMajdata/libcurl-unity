# libcurl-unity

A libcurl build tailored for unity

## Supported Platforms

| Platform | Architecture                   | Output                       | Minimum Version              |
| -------- | ------------------------------ | ---------------------------- | ---------------------------- |
| macOS    | ARM64                          | `libcurl.dylib`              | macOS 11.0+ (Big Sur)        |
| macOS    | x86_64                         | `libcurl.dylib`              | macOS 10.14+ (Mojave)        |
| iOS      | ARM64                          | `libcurl.a` (static library) | iOS 12.0                     |
| Android  | arm64-v8a, armeabi-v7a, x86_64 | `libcurl.so`                 | Android API 22 (Android 5.1) |
| OpenHarmony | arm64-v8a                  | `libcurl.so`                 | Not device-verified          |
| Windows  | x64, x86                       | `libcurl.dll`                | Windows 7 SP1+               |

## Dependencies

All dependencies are built as static libraries and linked into a single distributable library

| Library                                 | Version | Purpose                               |
| --------------------------------------- | ------- | ------------------------------------- |
| [curl](https://curl.se/)                | 8.21.0  | Core HTTP client functionality        |
| [OpenSSL](https://www.openssl.org/)     | 3.6.2   | TLS / HTTPS support                   |
| [nghttp2](https://nghttp2.org/)         | 1.68.1  | HTTP/2 support                        |
| [nghttp3](https://nghttp2.org/nghttp3/) | 1.15.0  | HTTP/3 support                        |
| [ngtcp2](https://nghttp2.org/ngtcp2/)   | 1.21.0  | QUIC transport support                |
| [zlib](https://zlib.net/)               | 1.3.2   | Compression support (including OHOS) |

## Project Structure

```
libcurl-unity/
├── deps/                       # Dependency sources (git submodules)
│   ├── curl/                   #   libcurl
│   ├── openssl/                #   OpenSSL
│   ├── nghttp2/                #   HTTP/2
│   ├── nghttp3/                #   HTTP/3
│   ├── ngtcp2/                 #   QUIC
│   └── zlib/                   #   zlib
├── bridge/                     # C bridge layer
│   ├── curl_unity_bridge.c     #   Variadic function wrappers
│   └── exports.def             #   Windows DLL export definitions
└── scripts/                    # Build scripts & utilities
    ├── build.sh                #   Main build script (macOS/iOS/Android)
    ├── build-openharmony.sh    #   OpenHarmony arm64 cross-build
    ├── verify-openharmony.sh   #   ELF and Unity export checks
    ├── build-windows.bat       #   Windows build script (MSVC)
    └── ...
```

## Building

### Requirements

* **macOS/iOS/Android**: macOS (Apple Silicon), Xcode 15+, CMake, Ninja
* **Android**: Android NDK required (via `ANDROID_NDK_HOME` or automatic detection)
* **Windows**: Windows build environment with MSVC (Visual Studio 2017+), CMake, Ninja, and Perl

### Quick Start

```bash
# Build all platforms
./scripts/build-macos.sh            # macOS ARM64 + x86_64 → universal binary
./scripts/build-ios.sh              # iOS ARM64 static library
./scripts/build-android.sh          # Android armv7 + arm64 + x86_64
scripts\build-windows-x64.bat       # Windows x64
scripts\build-windows-x86.bat       # Windows x86
```

### OpenHarmony arm64

Use a Linux filesystem (including WSL2), Bash, CMake, Ninja, GNU Make, Perl,
Python 3 and the OpenHarmony native SDK. Use paths without whitespace. With
WSL2, check out the sources inside Linux so that submodule scripts retain
Unix line endings and executable bits.

```bash
git submodule update --init --recursive
export OHOS_NDK_HOME=/path/to/openharmony/native
# Only if the SDK's own LLVM cannot run on this host:
# export OHOS_LLVM_HOME=/path/to/host-llvm
./scripts/build-openharmony.sh --jobs 8
./scripts/verify-openharmony.sh  # recheck the packaged library
```

`OHOS_LLVM_HOME` must contain `bin/` with clang, clang++, ld.lld, llvm-ar,
llvm-ranlib, llvm-nm and llvm-readelf. The compiler must support
`aarch64-linux-ohos`. The build still uses the SDK sysroot and compiler-rt.
The Linux cross-build was tested with Clang 18 and SDK 26.0.1.130.

Each run recreates `build/ohos-arm64/` and stages `libcurl.so` and
`ThirdPartyNotices.txt` in `output/OpenHarmony/arm64-v8a/`. Distribute both
files. The library uses the Unity C bridge, static TLS, HTTP/2, HTTP/3 and
zlib dependencies, and the system CA directory `/etc/security/certificates`.
Do not substitute the Android library of the same architecture.

Before staging, the build checks the generated curl feature and CA settings,
the ELF architecture, SONAME, 16 KiB load alignment, dynamic dependencies and
exact export set from `bridge/exports.map`. The standalone checker also accepts
a library path and an optional matching `curl_config.h`. These checks do not
exercise the device loader, DNS, TLS trust or HTTP transfers. Test those in a
network-enabled OpenHarmony application with certificate verification enabled.

## References

- [4AVolcano/curl-unity](https://github.com/4AVolcano/curl-unity)
