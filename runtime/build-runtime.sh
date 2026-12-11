#!/bin/bash
# Builds the launcher's own Wine runtime from CodeWeavers' published CrossOver source,
# adds DXMT from its upstream release, bundles the libraries Wine loads at run time,
# and packs everything into one relocatable tarball.
#
# Runs on an Apple Silicon Mac (GitHub's macOS runners or your own Mac):
#   - Wine is built for x86_64 (it runs under Rosetta 2), with WoW64 so 32-bit Windows
#     programs (for example Nexon's NGService.exe) work too.
#   - Build tools (bison, mingw-w64) come from the native Homebrew in /opt/homebrew.
#   - Libraries Wine loads at run time (FreeType, GnuTLS and what GnuTLS needs) must be x86_64.
#     Homebrew no longer installs x86_64 packages on Apple Silicon, so `deps` builds them from
#     their official source releases into $WORK/x86.
#
# Usage: runtime/build-runtime.sh deps|fetch|configure|build|dxmt|bundle|package|all
#        runtime/build-runtime.sh dxmt && runtime/build-runtime.sh repack <runtime .tar.xz>
#        runtime/build-runtime.sh fetch && runtime/build-runtime.sh configure \
#          && runtime/build-runtime.sh repack-server <runtime .tar.xz>   (only wineserver changed)
#        runtime/build-runtime.sh repack-files <runtime .tar.xz> <file>...  (only these files changed)
#        VARIANT=lite runtime/build-runtime.sh overlay <runtime .tar.xz> [<file>...]
#          (an engine for the launcher's engine picker: only the files that differ from that runtime.
#           When the standard runtime has every switch, name no files: the package is the defaults file.
#           On top of p13 the low-spec engine needs dxmt-apply.py 11, which p13 was built without:
#           run 'dxmt' and name dxmt/x86_64-unix/winemetal.so dxmt/x86_64-windows/d3d11.dll)
#        PATCH_REV=<new revision> runtime/build-runtime.sh repack-clean <runtime .tar.xz>
#          (the same files packed again without what a package must not carry: see scrub_build_paths, pack_tar)
# Env:   CX_VER (default 26.3.0), DXMT_VER (default v0.80), WORK (default ./runtime-work), JOBS
#        CX_SHA256, DXMT_SHA256, DXMT_COMMIT: for a version this script has no pinned value for (see
#        "Pinned sources" below). Every download and clone is checked before it is unpacked or built.
#        KEEP_BUILD_PATHS=1: pack the files as they were built (see scrub_build_paths)
#        VARIANT (default none): another engine from the same binaries. The package gets
#        share/wine/azur-engine.env (runtime/patches/apply.py 12) and "-<variant>" at the end of its name.
#          lite  low-spec engine: fewer controller reports, texture uploads sent every 16 MB
#                (dxmt-apply.py 10, in the standard d3d11.dll from p13), device reads without the memory
#                lock, display description cache, fewer frames while the game window cannot be seen
#                (dxmt-apply.py 11, in winemetal.so and d3d11.dll), initializations that DXMT would skip
#                made again (dxmt-apply.py 12, in d3d11.dll)
#          test  test engine: the next experiments (p13: QueryPerformanceCounter without a system call)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CX_VER="${CX_VER:-26.3.0}"
DXMT_VER="${DXMT_VER:-v0.80}"
PATCH_REV="${PATCH_REV:-p16}"   # bump when runtime/patches changes (p16: apply.py 16, the standard runtime: p13r2 with a new 32-bit ntdll.dll; p15: dxmt-apply.py 12)
VARIANT="${VARIANT:-}"          # "" (standard engine), "lite" (low-spec engine) or "test" (test engine)
WORK="${WORK:-$PWD/runtime-work}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
SRC_URL="https://media.codeweavers.com/pub/crossover/source/crossover-sources-${CX_VER}.tar.gz"
DXMT_URL="https://github.com/3Shain/dxmt/releases/download/${DXMT_VER}/dxmt-${DXMT_VER}-builtin.tar.gz"
ARM_BREW=/opt/homebrew/bin/brew
SRC="$WORK/wine-src"
BLD="$WORK/wine-build"
DIST="$WORK/dist/wine"
X86="$WORK/x86"          # x86_64 libraries built from source
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"

say() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
# configure/libtool break on paths with spaces (e.g. ~/Library/Application Support).
case "$WORK" in *" "*) die "WORK must not contain spaces: $WORK (try WORK=\$HOME/azur-runtime-build)";; esac
case "$VARIANT" in ""|lite|test) ;; *) die "unknown VARIANT: $VARIANT (leave it empty or use lite or test)";; esac

# Download with resume and retries; keeps a .part file until complete. Extra URLs are mirrors.
fetch_url() { # out url [mirror...]
  local out="$1" u; shift
  [ -f "$out" ] && return 0
  for u in "$@"; do
    curl -fL --retry 5 --retry-all-errors --retry-delay 3 -C - -o "$out.part" "$u" && { mv "$out.part" "$out"; return 0; }
    echo "download failed from $u, trying next" >&2
  done
  die "could not download ${out##*/}"
}

# Pinned sources. A download is used only if its sha256 is the one written here, and a git clone only
# if its HEAD is the commit written here (a tag or a file on a server can be replaced; these cannot).
# The values are the ones the first runtime was built from (build-runtime workflow run of 2026-11-25,
# which printed them) and match what the publishers list. To build another version, check the new
# file against its publisher, then add a line here or give CX_SHA256 / DXMT_SHA256 / DXMT_COMMIT.
pinned_sha256() { # <file name>  prints nothing for a file that is not pinned
  case "$1" in
    crossover-sources-26.3.0.tar.gz) echo ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872 ;;
    dxmt-v0.80-builtin.tar.gz)       echo 8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d ;;
  esac
}
pinned_commit() { # <repository>@<tag>  prints nothing for a tag that is not pinned
  case "$1" in
    dxmt@v0.80)          echo 589adb780354b461645b29999cefaf533594ee99 ;;
    llvm@llvmorg-15.0.7) echo 8dfdcc7b7bf66834a761bd8de445840ef68e4d1a ;;
  esac
}
CX_SHA256="${CX_SHA256:-$(pinned_sha256 "crossover-sources-${CX_VER}.tar.gz")}"
DXMT_SHA256="${DXMT_SHA256:-$(pinned_sha256 "dxmt-${DXMT_VER}-builtin.tar.gz")}"
DXMT_COMMIT="${DXMT_COMMIT:-$(pinned_commit "dxmt@${DXMT_VER}")}"
LLVM_TAG=llvmorg-15.0.7
LLVM_COMMIT="$(pinned_commit "llvm@$LLVM_TAG")"

# Stops unless the file has the pinned sha256. A file that does not match is renamed, so it is
# neither unpacked now nor taken for a finished download by the next run.
check_sha256() { # <file> <sha256> <how to give one for another version>
  local f="$1" want="$2" got
  [ -n "$want" ] || die "${f##*/} has no pinned sha256: check the file against its publisher, then $3"
  got="$(shasum -a 256 "$f" | cut -d' ' -f1)"
  if [ "$got" != "$want" ]; then
    mv -f "$f" "$f.rejected"
    die "${f##*/} is not the pinned file (sha256 $got, expected $want). Not unpacked; kept as ${f##*/}.rejected"
  fi
  echo "${f##*/} sha256 ok: $got"
}
# Stops unless the clone's HEAD is the pinned commit (submodules are fixed by that commit's tree).
check_commit() { # <clone> <commit> <name> <how to give one for another version>
  local got
  [ -n "$2" ] || die "$3 has no pinned commit: check the tag against its publisher, then $4"
  got="$(git -C "$1" rev-parse HEAD)"
  [ "$got" = "$2" ] || die "$3 is not the pinned commit (HEAD $got, expected $2). Not built; the clone is in $1"
  echo "$3 commit ok: $got"
}

# Official source releases of the x86_64 libraries: name|sha256|url[|mirror...]
LIB_SOURCES="
gmp|a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898|https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz
nettle|b0fcdd7fc0cdea6e80dcf1dd85ba794af0d5b4a57e26397eee3bc193272d9132|https://ftp.gnu.org/gnu/nettle/nettle-3.10.1.tar.gz
gnutls|69e113d802d1670c4d5ac1b99040b1f2d5c7c05daec5003813c049b5184820ed|https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.9.tar.xz|https://mirrors.dotsrc.org/gcrypt/gnutls/v3.8/gnutls-3.8.9.tar.xz
freetype|0550350666d427c74daeb85d5ac7bb353acba5f76956395995311a9c6f063289|https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.xz|https://downloads.sourceforge.net/project/freetype/freetype2/2.13.3/freetype-2.13.3.tar.xz
"

x86_env() {
  export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" OBJC="clang -arch x86_64"
  export CPPFLAGS="-I$X86/include" LDFLAGS="-L$X86/lib"
  export PKG_CONFIG_LIBDIR="$X86/lib/pkgconfig" PKG_CONFIG_PATH=""
}

build_lib() { # name  (configure args follow)
  local name="$1"; shift
  local urls; urls="$(printf '%s\n' "$LIB_SOURCES" | awk -F'|' -v n="$name" '$1==n{for(i=3;i<=NF;i++)print $i}')"
  local sha; sha="$(printf '%s\n' "$LIB_SOURCES" | awk -F'|' -v n="$name" '$1==n{print $2}')"
  local url="${urls%%$'\n'*}"
  local tarball="$WORK/dl/${url##*/}" dir="$WORK/libsrc/$name"
  [ -f "$X86/.done-$name" ] && { echo "$name: already built"; return 0; }
  mkdir -p "$WORK/dl" "$WORK/libsrc"
  # shellcheck disable=SC2086
  fetch_url "$tarball" $urls
  check_sha256 "$tarball" "$sha" "write it in LIB_SOURCES"
  rm -rf "$dir"; mkdir -p "$dir"; tar -xf "$tarball" -C "$dir" --strip-components 1
  say "Building $name (x86_64)"
  ( cd "$dir" && x86_env \
    && ./configure --prefix="$X86" --build=x86_64-apple-darwin --host=x86_64-apple-darwin \
         --enable-shared --disable-static "$@" > "$WORK/lib-$name.log" 2>&1 \
    && make -j"$JOBS" >> "$WORK/lib-$name.log" 2>&1 \
    && make install >> "$WORK/lib-$name.log" 2>&1 ) || { tail -40 "$WORK/lib-$name.log"; die "$name build failed"; }
  touch "$X86/.done-$name"
}

cmd_deps() {
  say "Build tools (native Homebrew)"
  "$ARM_BREW" install bison flex mingw-w64 pkgconf
  /usr/sbin/softwareupdate --install-rosetta --agree-to-license >/dev/null 2>&1 || true
  mkdir -p "$X86"
  build_lib gmp --disable-assembly
  build_lib nettle --disable-documentation --disable-openssl
  build_lib gnutls --with-included-libtasn1 --with-included-unistring --without-p11-kit \
    --without-idn --without-brotli --without-zstd --without-tpm --without-tpm2 --without-zlib \
    --disable-doc --disable-tools --disable-tests --disable-cxx --disable-nls --disable-guile
  build_lib freetype --without-harfbuzz --without-png --without-bzip2 --without-brotli --with-zlib
  ls "$X86/lib"/*.dylib
}

cmd_fetch() {
  mkdir -p "$WORK"
  local tgz="$WORK/crossover-sources-${CX_VER}.tar.gz"
  [ -f "$tgz" ] || { say "Downloading $SRC_URL"; fetch_url "$tgz" "$SRC_URL"; }
  check_sha256 "$tgz" "$CX_SHA256" "give it as CX_SHA256"
  say "Extracting sources/wine"
  rm -rf "$SRC" "$WORK/sources"
  tar -xzf "$tgz" -C "$WORK" sources/wine
  mv "$WORK/sources/wine" "$SRC"; rm -rf "$WORK/sources"
  echo "Wine source: $(cat "$SRC/VERSION" 2>/dev/null || echo unknown)"
  say "Applying runtime/patches"
  python3 -I "$HERE/patches/apply.py" "$SRC"
}

configure_env() {
  PATH="$(dirname "$ARM_BREW")/../opt/bison/bin:$(dirname "$ARM_BREW")/../opt/flex/bin:$(dirname "$ARM_BREW"):$PATH"
  export PATH
  # Only our x86_64 libraries may be found, never the arm64 ones in /opt/homebrew.
  x86_env
}

cmd_configure() {
  [ -d "$SRC" ] || die "run fetch first"
  configure_env
  rm -rf "$BLD"; mkdir -p "$BLD"
  say "configure (x86_64 + WoW64, probes run under Rosetta)"
  (cd "$BLD" && "$SRC/configure" \
      --prefix=/ \
      --build=x86_64-apple-darwin --host=x86_64-apple-darwin \
      --enable-archs=i386,x86_64 \
      --disable-tests \
      --with-freetype --with-gnutls --with-coreaudio --without-sdl \
      --without-x --without-vulkan --without-gstreamer --without-krb5 --without-cups \
      --without-sane --without-gphoto --without-pcap --without-usb --without-v4l2 \
      --without-capi --without-netapi --without-opencl --without-oss --without-pulse \
      --without-udev --without-unwind --without-inotify --without-dbus --without-wayland \
    ) 2>&1 | tee "$WORK/configure.log" | tail -40
  [ -f "$BLD/Makefile" ] || die "configure failed (see $WORK/configure.log)"
  # win32u still needs these names with --without-vulkan (Vulkan is only used if found at run time).
  sed -i '' 's|/\* #undef SONAME_LIBVULKAN \*/|#define SONAME_LIBVULKAN "libvulkan.1.dylib"|' "$BLD/include/config.h"
  sed -i '' 's|/\* #undef SONAME_LIBMOLTENVK \*/|#define SONAME_LIBMOLTENVK "libMoltenVK.dylib"|' "$BLD/include/config.h"
  grep -E 'SONAME_LIB(VULKAN|MOLTENVK)' "$BLD/include/config.h"
  grep -E '^configure: (WARNING|error)' "$WORK/configure.log" || true
}

cmd_build() {
  configure_env
  say "make -j$JOBS"
  (cd "$BLD" && make -j"$JOBS") > "$WORK/build.log" 2>&1 || { tail -60 "$WORK/build.log"; die "build failed"; }
  say "make install"
  rm -rf "$DIST"; mkdir -p "$DIST"
  (cd "$BLD" && make install DESTDIR="$DIST") > "$WORK/install.log" 2>&1 || { tail -40 "$WORK/install.log"; die "install failed"; }
  "$DIST/bin/wine" --version || true
}

# Copy a dylib and everything it links from $X86 into lib/, pointing references at
# @loader_path so the folder works wherever it is unpacked.
bundle_one() {
  local src="$1" name dep
  name="$(basename "$src")"
  [ -f "$DIST/lib/$name" ] && return 0
  cp -L "$src" "$DIST/lib/$name"; chmod u+w "$DIST/lib/$name"
  install_name_tool -id "@rpath/$name" "$DIST/lib/$name" 2>/dev/null
  for dep in $(otool -L "$src" | awk 'NR>1 {print $1}' | grep -F "$X86/"); do
    bundle_one "$(cd "$(dirname "$dep")" && pwd -P)/$(basename "$dep")"
    install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$DIST/lib/$name" 2>/dev/null
  done
}

cmd_bundle() {
  [ -x "$DIST/bin/wine" ] || die "run build first"
  say "Bundling x86_64 libraries"
  mkdir -p "$DIST/lib"
  local l
  for l in libfreetype.6.dylib libgnutls.30.dylib; do
    [ -f "$X86/lib/$l" ] || die "missing $X86/lib/$l"
    bundle_one "$X86/lib/$l"
  done
  # Wine dlopens these by plain name; the launcher sets DYLD_FALLBACK_LIBRARY_PATH to lib/.
  find "$DIST/lib" -maxdepth 1 -name '*.dylib' -exec codesign --force --sign - {} \; 2>/dev/null
  for f in "$DIST/lib"/*.dylib; do basename "$f"; done

  add_dxmt_upstream
  add_dxmt_patched
}

# DXMT: the upstream release (32-bit DLLs, nvapi64, nvngx), then our patched 64-bit build on top
# (cmd_dxmt, runtime/patches/dxmt-apply.py), which fixes GPU hangs that froze macOS.
add_dxmt_upstream() {
  say "Adding DXMT $DXMT_VER (upstream release)"
  local d="$WORK/dxmt"; rm -rf "$d"; mkdir -p "$d"
  fetch_url "$d/dxmt.tar.gz" "$DXMT_URL"
  check_sha256 "$d/dxmt.tar.gz" "$DXMT_SHA256" "give it as DXMT_SHA256"
  tar -xzf "$d/dxmt.tar.gz" -C "$d"
  local root; root="$(dirname "$(find "$d" -type d -name x86_64-windows | head -1)")"
  [ -d "$root/x86_64-windows" ] && [ -f "$root/x86_64-unix/winemetal.so" ] || die "unexpected DXMT layout: $(find "$d" -maxdepth 3 | head)"
  local arch f
  for arch in x86_64-windows i386-windows; do
    [ -d "$root/$arch" ] || continue
    for f in "$root/$arch"/*.dll; do
      f="$(basename "$f")"
      [ -f "$DIST/lib/wine/$arch/$f" ] && [ ! -f "$DIST/lib/wine/$arch/$f.wined3d" ] \
        && cp "$DIST/lib/wine/$arch/$f" "$DIST/lib/wine/$arch/$f.wined3d"
      cp "$root/$arch/$f" "$DIST/lib/wine/$arch/$f"
    done
  done
  cp "$root/x86_64-unix/winemetal.so" "$DIST/lib/wine/x86_64-unix/winemetal.so"
  ls "$root"/x86_64-windows
}

add_dxmt_patched() {
  local own="$WORK/dxmt-install" f
  [ -f "$own/x86_64-unix/winemetal.so" ] || die "patched DXMT missing: run '$0 dxmt' first"
  say "Adding patched DXMT build (runtime/patches/dxmt-apply.py)"
  for f in "$own"/x86_64-windows/*.dll; do cp "$f" "$DIST/lib/wine/x86_64-windows/"; basename "$f"; done
  cp "$own/x86_64-unix/winemetal.so" "$DIST/lib/wine/x86_64-unix/winemetal.so"
}

# Build DXMT $DXMT_VER from source with runtime/patches/dxmt-apply.py (64-bit DLLs + winemetal.so).
# Needs Xcode with the Metal toolchain (xcodebuild -downloadComponent MetalToolchain), meson,
# ninja, cmake, mingw-w64, and a Wine install with headers and import libraries ($DIST after
# `build`, or DXMT_WINE=<dir>, e.g. an unpacked runtime).
cmd_dxmt() {
  local xcode="${DXMT_XCODE:-/Applications/Xcode.app/Contents/Developer}" wine="${DXMT_WINE:-$DIST}"
  local src="$WORK/dxmt-src" llvm="$WORK/llvm-darwin"
  [ -f "$wine/lib/wine/x86_64-windows/libwinecrt0.a" ] || die "no Wine import libraries in $wine (set DXMT_WINE)"
  DEVELOPER_DIR="$xcode" xcrun -sdk macosx metal --version >/dev/null 2>&1 \
    || die "Metal compiler not usable: accept the Xcode license and run xcodebuild -downloadComponent MetalToolchain"
  "$ARM_BREW" install cmake ninja meson
  PATH="$(dirname "$ARM_BREW"):$PATH"; export PATH
  if [ ! -f "$llvm/lib/libLLVMCore.a" ]; then
    say "Building LLVM 15.0.7 (x86_64) for DXMT"
    [ -d "$WORK/llvm-project" ] || git clone -q --depth 1 --branch "$LLVM_TAG" https://github.com/llvm/llvm-project.git "$WORK/llvm-project"
    check_commit "$WORK/llvm-project" "$LLVM_COMMIT" "LLVM $LLVM_TAG" "write it in pinned_commit"
    cmake -B "$WORK/llvm-build" -S "$WORK/llvm-project/llvm" -DCMAKE_INSTALL_PREFIX="$llvm" \
      -DCMAKE_OSX_ARCHITECTURES=x86_64 -DLLVM_HOST_TRIPLE=x86_64-apple-darwin -DLLVM_ENABLE_ASSERTIONS=On \
      -DLLVM_ENABLE_ZSTD=Off -DCMAKE_BUILD_TYPE=Release -DLLVM_TARGETS_TO_BUILD="" -DLLVM_BUILD_TOOLS=Off \
      -DLLVM_INCLUDE_TESTS=Off -DLLVM_INCLUDE_BENCHMARKS=Off -DLLVM_INCLUDE_EXAMPLES=Off \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -G Ninja > "$WORK/llvm-cmake.log" 2>&1 || die "LLVM configure failed"
    cmake --build "$WORK/llvm-build" > "$WORK/llvm-build.log" 2>&1 || { tail -20 "$WORK/llvm-build.log"; die "LLVM build failed"; }
    cmake --install "$WORK/llvm-build" > /dev/null
  fi
  say "Building DXMT $DXMT_VER with runtime/patches/dxmt-apply.py"
  # DXMT itself needs macOS 14 (Sonoma) and uses C++ library features from macOS 13.3.
  export MACOSX_DEPLOYMENT_TARGET=14.0
  rm -rf "$src"
  git clone -q --depth 1 --branch "$DXMT_VER" --recurse-submodules --shallow-submodules https://github.com/3Shain/dxmt.git "$src"
  check_commit "$src" "$DXMT_COMMIT" "DXMT $DXMT_VER" "give it as DXMT_COMMIT"
  python3 -I "$HERE/patches/dxmt-apply.py" "$src"
  rm -rf "$WORK/dxmt-install"
  ( cd "$src" \
    && meson setup --cross-file build-win64.txt -Dnative_llvm_path="$llvm" -Dwine_install_path="$wine" \
         build64 --buildtype release --prefix "$WORK/dxmt-install" --strip > "$WORK/dxmt-meson.log" 2>&1 \
    && DEVELOPER_DIR="$xcode" ninja -C build64 > "$WORK/dxmt-build.log" 2>&1 \
    && DEVELOPER_DIR="$xcode" meson install -C build64 > /dev/null 2>&1 ) \
    || { tail -30 "$WORK/dxmt-build.log" 2>/dev/null; die "DXMT build failed (logs in $WORK)"; }
  find "$WORK/dxmt-install" -name '*.dll.a' -delete
  ls "$WORK/dxmt-install"/x86_64-windows "$WORK/dxmt-install"/x86_64-unix
}

# Re-package an existing runtime with the current DXMT (no Wine rebuild): repack <runtime .tar.xz>
cmd_repack() {
  local base="${1:?usage: repack <runtime .tar.xz>}"
  say "Unpacking $base"
  rm -rf "$WORK/dist"; mkdir -p "$WORK/dist"
  tar -xJf "$base" -C "$WORK/dist"
  [ -x "$DIST/bin/wine" ] || die "no wine/ in $base"
  add_dxmt_patched   # the base runtime already has the upstream DXMT files
  cmd_package
}

# Re-package an existing runtime with wineserver rebuilt from the patched source (no full Wine rebuild).
# Used when a revision only changes server/ (p7: fd-poll-guard). Needs fetch and configure first.
cmd_repack_server() {
  local base="${1:?usage: repack-server <runtime .tar.xz>}" minos
  [ -f "$BLD/Makefile" ] || die "run fetch and configure first"
  python3 -I "$HERE/patches/apply.py" "$SRC"
  say "Building server/wineserver (macOS $MACOSX_DEPLOYMENT_TARGET and later)"
  rm -f "$BLD"/server/*.o "$BLD/server/wineserver"   # always recompile with this deployment target
  (cd "$BLD" && make -j"$JOBS" server/wineserver) > "$WORK/server-build.log" 2>&1 \
    || { tail -30 "$WORK/server-build.log"; die "wineserver build failed"; }
  # awk reads otool's whole output (no early exit): with pipefail an early exit can kill otool and fail the script.
  minos="$(otool -l "$BLD/server/wineserver" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/&&!done{print $2; done=1}')"
  [ "$minos" = "$MACOSX_DEPLOYMENT_TARGET" ] || die "wineserver targets macOS $minos, expected $MACOSX_DEPLOYMENT_TARGET"
  say "Unpacking $base"
  rm -rf "$WORK/dist"; mkdir -p "$WORK/dist"
  tar -xJf "$base" -C "$WORK/dist"
  [ -x "$DIST/bin/wine" ] || die "no wine/ in $base"
  install -m 755 "$BLD/server/wineserver" "$DIST/bin/wineserver"
  cmd_package
}

# Re-package an existing runtime with only the named files replaced (no full Wine or DXMT install).
# Used when a revision changes a few modules (p8: d3d11.dll for auto HDR, winecoreaudio.so).
#   dxmt/<arch>/<file>  from $WORK/dxmt-install (run 'dxmt' first)
#   dlls/<dir>/<file>   Wine module built from the patched source (run 'fetch' and 'configure' first);
#                       a .so goes to x86_64-unix, a file under i386-windows/ to i386-windows, others to x86_64-windows
cmd_repack_files() {
  local base="${1:?usage: repack-files <runtime .tar.xz> <file>...}" f src dst minos wine_mod="" replaced=(); shift
  [ $# -gt 0 ] || [ -n "${OVERLAY_ONLY:-}" ] || die "name the files to replace"
  for f in "$@"; do
    case "$f" in dlls/*) wine_mod=1 ;; dxmt/*) ;; *) die "unknown file $f (dxmt/<arch>/<file> or dlls/<dir>/<file>)" ;; esac
  done
  if [ -n "$wine_mod" ]; then
    [ -f "$BLD/Makefile" ] || die "run fetch and configure first"
    python3 -I "$HERE/patches/apply.py" "$SRC"
  fi
  say "Unpacking $base"
  rm -rf "$WORK/dist"; mkdir -p "$WORK/dist"
  tar -xJf "$base" -C "$WORK/dist"
  [ -x "$DIST/bin/wine" ] || die "no wine/ in $base"
  for f in "$@"; do
    case "$f" in
      dxmt/*)
        src="$WORK/dxmt-install/${f#dxmt/}"; dst="$DIST/lib/wine/${f#dxmt/}" ;;
      dlls/*)
        (cd "$BLD" && make -j"$JOBS" "$f") > "$WORK/module-build.log" 2>&1 \
          || { tail -30 "$WORK/module-build.log"; die "$f build failed"; }
        src="$BLD/$f"
        case "$f" in
          *.so)
            dst="$DIST/lib/wine/x86_64-unix/${f##*/}"
            minos="$(otool -l "$src" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/&&!done{print $2; done=1}')"
            [ "$minos" = "$MACOSX_DEPLOYMENT_TARGET" ] || die "$f targets macOS $minos, expected $MACOSX_DEPLOYMENT_TARGET" ;;
          */i386-windows/*) dst="$DIST/lib/wine/i386-windows/${f##*/}" ;;   # p16: the 32-bit ntdll.dll
          *) dst="$DIST/lib/wine/x86_64-windows/${f##*/}" ;;
        esac ;;
    esac
    [ -f "$src" ] || die "missing $src"
    [ -f "$dst" ] || die "${dst#$DIST/} is not in $base"
    cp -f "$src" "$dst"
    echo "replaced ${dst#$DIST/}"
    replaced+=("wine/${dst#$DIST/}")
  done
  if [ -n "${OVERLAY_ONLY:-}" ]; then
    [ -n "$VARIANT" ] || die "overlay needs VARIANT (lite or test)"
    write_engine_defaults; write_sources
    pack_overlay ${replaced[@]+"${replaced[@]}"}   # bash 3.2 with set -u: an empty array must not be expanded
  else
    cmd_package
  fi
}

# Pack an existing runtime again with no file replaced. What changes is what cmd_package takes out
# (scrub_build_paths, pack_tar) and SOURCES.txt, which names the new revision: give it as PATCH_REV.
# The programs are the same byte for byte apart from the replaced folder name and, in lib/*.dylib, the
# code signature made again for it.
cmd_repack_clean() {
  local base="${1:?usage: repack-clean <runtime .tar.xz>}"
  say "Unpacking $base"
  rm -rf "$WORK/dist"; mkdir -p "$WORK/dist"
  tar -xJf "$base" -C "$WORK/dist"
  [ -x "$DIST/bin/wine" ] || die "no wine/ in $base"
  cmd_package
}

# overlay <runtime .tar.xz> [<file>...]: like repack-files, but packs only what differs from that
# runtime (the replaced files, share/wine/azur-engine.env and SOURCES.txt). The launcher's engine
# picker puts these on top of the standard runtime. Packing again changes the checksum (file times).
# With no files (p13 and later, where the standard runtime already has every switch) the package is
# only the defaults file and SOURCES.txt, a few KB instead of 9 MB.
cmd_overlay() { OVERLAY_ONLY=1 cmd_repack_files "$@"; }

pack_overlay() { # <path under dist>...
  local name="azur-engine-overlay-${PATCH_REV}-${VARIANT}" out="$WORK/out"
  mkdir -p "$out"
  rm -f "$out/$name.tar.xz" "$out/$name.tar.xz.sha256"   # an archive of an earlier run must not stay if this one stops
  [ $# -eq 0 ] || (cd "$WORK/dist" && scrub_build_paths "$@")
  say "Packing $name.tar.xz"
  pack_tar "$out/$name.tar.xz" "$@" wine/share/wine/azur-engine.env wine/SOURCES.txt
  (cd "$out" && shasum -a 256 "$name.tar.xz" > "$name.tar.xz.sha256")
  ls -la "$out/$name.tar.xz"; cat "$out/$name.tar.xz.sha256"
}

# What is built on your own Mac carries its paths: the debug information of Wine's modules, the __FILE__
# strings of the LLVM in winemetal.so, the "from <path>" line of the headers widl writes. Under a home
# folder those paths name the account. scrub-home.py puts another name of the same length there, so
# nothing else in a file changes, and signs again the files whose signature that breaks (lib/*.dylib).
# It fails when the name is left in any other spelling, and then nothing is packed.
# KEEP_BUILD_PATHS=1 skips this: on GitHub's runners (they build in /Users/runner, a word the check for
# what is left also finds in other places) or to debug a build of your own with its real source paths.
scrub_build_paths() { # <file or folder>...
  if [ -n "${KEEP_BUILD_PATHS:-}" ]; then echo "KEEP_BUILD_PATHS is set: build paths stay in the files"; return 0; fi
  say "Replacing build-machine paths"
  python3 -I "$HERE/scrub-home.py" --sign "$@" \
    || die "the home folder's name is left in the files named above (or one could not be signed again): nothing packed"
}

# No owner names and no macOS metadata (AppleDouble files, extended attributes) in the archive: it should
# not show where it was packed. Up to p13 every header of the runtime archive named the owner, and every
# file came with a second "._" member.
pack_tar() { # <archive> <path under dist>...
  local archive="$1"; shift
  (cd "$WORK/dist" && COPYFILE_DISABLE=1 tar --numeric-owner --no-xattrs -cJf "$archive" "$@")
}

# The other engines are the same build with other defaults (runtime/patches/apply.py 12).
write_engine_defaults() {
  local f="$DIST/share/wine/azur-engine.env"
  rm -f "$f"
  case "$VARIANT" in
    lite) cat > "$f" <<'EOF'
# Azur Promilia Launcher: defaults of the low-spec engine (runtime/build-runtime.sh, VARIANT=lite).
# Every Wine process sets these at startup unless the variable is already set.
# Controller input: pass on at most 60 reports a second (a DualSense sends 250). The game's main thread
# reads every report itself, 0.2 ms each, so this is main thread time as well as helper process time.
# The launcher may set WINE_AZUR_HID_MAX_HZ to the display's refresh rate on faster displays.
WINE_AZUR_HID_MAX_HZ=60
# Device reads do not hold the memory lock across the round trip to wineserver.
WINE_AZUR_VIRTUAL_BOUNCE=1
# Keep the display's colour description for 2 s instead of asking macOS every time.
DXMT_DISPLAY_DESC_CACHE_MS=2000
# Texture data given at creation goes to the GPU every 16 MB instead of only at the next frame, so a
# loading burst reuses three 32 MB staging blocks instead of growing by its own size (dxmt-apply.py 10).
DXMT_STAGING_CAP_MB=16
# While no part of the game window can be seen (minimized or fully covered) its frames are paced: 30 a
# second from one second on, 15 a second from one minute on. macOS does not slow such a window, and the
# frame cap is not kept for it either (dxmt-apply.py 11). The launcher sets 0 after a hang with it.
DXMT_HIDDEN_FPS=15
# A texture or buffer initialization that DXMT could not queue at once (command heap full, zero buffer
# grown, no upload block) is made again instead of being skipped, and an upload that failed on the GPU
# is named in the d3d11 log (dxmt-apply.py 12). The launcher sets 0 after a hang with it.
DXMT_INIT_GUARD=1
EOF
      ;;
    test) cat > "$f" <<'EOF'
# Azur Promilia Launcher: defaults of the test engine (runtime/build-runtime.sh, VARIANT=test).
# Every Wine process sets these at startup unless the variable is already set.
# The launcher stops reading this file (AZUR_NO_ENGINE_DEFAULTS=1) after the game hangs or crashes with it.
# The two switches it turned on up to p12 made no measurable difference in the game (runtime/patches/apply.py 10,
# runtime/patches/dxmt-apply.py 7): WINE_AZUR_VIRTUAL_BOUNCE=1, DXMT_DISPLAY_DESC_CACHE_MS=2000.
# QueryPerformanceCounter from rdtsc in user mode instead of a system call (runtime/patches/apply.py 15).
WINE_AZUR_QPC_USER=1
EOF
      ;;
  esac
}

cmd_package() {
  [ -x "$DIST/bin/wine" ] || die "run build first"
  local name="azur-runtime-cx${CX_VER}-dxmt${DXMT_VER#v}-${PATCH_REV}${VARIANT:+-$VARIANT}" out="$WORK/out"
  mkdir -p "$out"
  rm -f "$out/$name.tar.xz" "$out/$name.tar.xz.sha256"   # an archive of an earlier run must not stay if this one stops
  write_engine_defaults
  write_sources
  scrub_build_paths "$DIST"
  say "Packing $name.tar.xz"
  pack_tar "$out/$name.tar.xz" wine
  (cd "$out" && shasum -a 256 "$name.tar.xz" > "$name.tar.xz.sha256")
  ls -la "$out"; cat "$out/$name.tar.xz.sha256"
}

write_sources() {
  cat > "$DIST/SOURCES.txt" <<EOF
This runtime was built by runtime/build-runtime.sh in https://github.com/SELCORE/azur-promilia-launcher

Wine:  CodeWeavers CrossOver ${CX_VER} source (LGPL-2.1-or-later), with the small patches
       in runtime/patches/apply.py (revision ${PATCH_REV}${VARIANT:+, engine variant ${VARIANT}: see share/wine/azur-engine.env})
       ${SRC_URL}${CX_SHA256:+
       sha256 ${CX_SHA256}}
DXMT:  ${DXMT_VER} by Feifan He for CodeWeavers (LGPL-2.1-or-later)
       https://github.com/3Shain/dxmt/tree/${DXMT_VER}${DXMT_COMMIT:+ (commit ${DXMT_COMMIT})}
       64-bit DLLs and winemetal.so built from that source with the GPU hang fixes and
       auto HDR in runtime/patches/dxmt-apply.py; 32-bit DLLs, nvapi64 and nvngx from the
       upstream release
Bundled libraries, built from their official source releases by the same script:
$(printf '%s\n' "$LIB_SOURCES" | awk -F'|' 'NF>=3{print "  "$1": "$3" (sha256 "$2")"}')
  (GMP, Nettle, GnuTLS: LGPL; FreeType: FreeType License)
EOF
}

case "${1:-all}" in
  deps) cmd_deps ;; fetch) cmd_fetch ;; configure) cmd_configure ;; build) cmd_build ;;
  bundle) cmd_bundle ;; package) cmd_package ;; dxmt) cmd_dxmt ;; repack) shift; cmd_repack "$@" ;;
  repack-server) shift; cmd_repack_server "$@" ;;
  repack-files) shift; cmd_repack_files "$@" ;;
  repack-clean) shift; cmd_repack_clean "$@" ;;
  overlay) shift; cmd_overlay "$@" ;;
  all) cmd_deps; cmd_fetch; cmd_configure; cmd_build; cmd_dxmt; cmd_bundle; cmd_package ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 1 ;;
esac
