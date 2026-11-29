#!/usr/bin/env bash
# Builds FFmpeg (LGPL 2.1, trimmed) as MSVC x64 DLLs and packages it, with everything a release
# needs: the zip, its debug symbols, every source it was built from, the configure log, a
# build-info file and SHA256SUMS. Run from an MSYS2 shell that inherits an MSVC x64 developer
# environment (cl, link, lib, cmake and ninja on PATH); .github/workflows/ffmpeg.yml does that.
#
#   ffmpeg/build.sh [work-dir]      default: ./work. Assets land in <work-dir>/dist.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=ffmpeg/pins.env
. "$here/pins.env"
work=$(mkdir -p "${1:-work}" && cd "${1:-work}" && pwd)
name="ffmpeg-${FFMPEG_VERSION}-lgpl2.1-r${FFMPEG_REVISION}"
dl="$work/dl" src="$work/src" deps="$work/deps" build="$work/build" stage="$work/stage/$name-win64"
dist="$work/dist"
rm -rf "$src" "$deps" "$build" "$work/stage" "$dist"
mkdir -p "$dl" "$src" "$deps/include" "$deps/lib/pkgconfig" "$build" "$stage" "$dist"
win() { cygpath -m "$1"; }

# Downloads $1 to $dl/$3 unless it is already there, and fails unless its SHA-256 is $2.
fetch() {
  local url=$1 sha=$2 out="$dl/$3"
  if [ ! -f "$out" ] || ! echo "$sha  $out" | sha256sum -c --status; then
    curl -fsSL --retry 3 --retry-all-errors -o "$out.part" "$url"
    mv "$out.part" "$out"
  fi
  echo "$sha  $out" | sha256sum -c
}
fetch "$FFMPEG_URL" "$FFMPEG_SHA256" "ffmpeg-$FFMPEG_VERSION.tar.xz"
fetch "$NVCODEC_URL" "$NVCODEC_SHA256" "nv-codec-headers-$NVCODEC_VERSION.tar.gz"
fetch "$AMF_URL" "$AMF_SHA256" "AMF-headers-v$AMF_VERSION.tar.gz"
fetch "$LIBVPL_URL" "$LIBVPL_SHA256" "libvpl-$LIBVPL_VERSION.tar.gz"
fetch "$NASM_URL" "$NASM_SHA256" "nasm-$NASM_VERSION-win64.zip"

for archive in "ffmpeg-$FFMPEG_VERSION.tar.xz" "nv-codec-headers-$NVCODEC_VERSION.tar.gz" \
  "AMF-headers-v$AMF_VERSION.tar.gz" "libvpl-$LIBVPL_VERSION.tar.gz"; do
  tar -xf "$dl/$archive" -C "$src"
done
unzip -q "$dl/nasm-$NASM_VERSION-win64.zip" -d "$src"
export PATH="$src/nasm-$NASM_VERSION:$PATH"
nasm -v

# pkg-config files with absolute Windows paths (D:/...), which cl and link take as they are.
pc_prefix() { sed -i -e "s|^prefix=.*|prefix=$(win "$deps")|" -e 's|^libdir=.*|libdir=${prefix}/lib|' \
  -e 's|^includedir=.*|includedir=${prefix}/include|' "$1"; }

# NVENC headers (header-only, loaded at run time from the NVIDIA driver).
make -C "$src/nv-codec-headers-$NVCODEC_VERSION" PREFIX="$deps" install
pc_prefix "$deps/lib/pkgconfig/ffnvcodec.pc"

# AMF headers (header-only, loaded at run time from the AMD driver).
cp -r "$src/amf-headers-v$AMF_VERSION/AMF" "$deps/include/"

# The VPL dispatcher, static and /MD, linked into avcodec. It reads the registry (advapi32).
cmake -S "$(win "$src/libvpl-$LIBVPL_VERSION")" -B "$(win "$build/libvpl")" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF \
  -DINSTALL_EXAMPLES=OFF -DCMAKE_INSTALL_PREFIX="$(win "$deps")"
cmake --build "$(win "$build/libvpl")"
cmake --install "$(win "$build/libvpl")"
pc_prefix "$deps/lib/pkgconfig/vpl.pc"
sed -i -e 's|^Libs:.*|Libs: -L${libdir} -lvpl -ladvapi32 -lole32 -luuid -lgdi32|' "$deps/lib/pkgconfig/vpl.pc"
cat "$deps/lib/pkgconfig/vpl.pc" "$deps/lib/pkgconfig/ffnvcodec.pc"

# FFmpeg.
mapfile -t flags < <(sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$here/configure-flags.txt")
prefix="$work/install"
rm -rf "$prefix"
cd "$build"
mkdir ffmpeg && cd ffmpeg
export PKG_CONFIG_PATH="$deps/lib/pkgconfig"
"$src/ffmpeg-$FFMPEG_VERSION/configure" --prefix="$prefix" "${flags[@]}" \
  --extra-cflags="-I$(win "$deps/include")" || { tail -n 80 ffbuild/config.log; exit 1; }
cp ffbuild/config.log "$dist/$name-config.log"
make -j"$(nproc)"
make install

# The layout CELERBEAM_FFMPEG_ROOT expects: include/, lib/<name>.lib, bin/<name>-<major>.dll.
cp -r "$prefix/include" "$stage/"
mkdir -p "$stage/lib" "$stage/bin"
cp "$prefix"/bin/*.dll "$stage/bin/"
# MSVC builds install the import libraries next to the DLLs.
cp "$prefix"/bin/*.lib "$stage/lib/"
cp "$prefix"/lib/*.def "$stage/lib/" 2>/dev/null || true

mkdir -p "$stage/licenses"
cp "$src/ffmpeg-$FFMPEG_VERSION/COPYING.LGPLv2.1" "$stage/licenses/FFmpeg-COPYING.LGPLv2.1.txt"
cp "$src/ffmpeg-$FFMPEG_VERSION/LICENSE.md" "$stage/licenses/FFmpeg-LICENSE.md"
cp "$src/libvpl-$LIBVPL_VERSION/LICENSE" "$stage/licenses/libvpl-LICENSE.txt"
# The two header packages carry their licence in each header.
sed -n '1,/\*\//p' "$deps/include/ffnvcodec/nvEncodeAPI.h" > "$stage/licenses/nv-codec-headers-LICENSE.txt"
sed -n '/^\/\//!q;p' "$deps/include/AMF/core/Factory.h" > "$stage/licenses/AMF-LICENSE.txt"

# Prove the packaged libraries are what they should be, against the zip's own files.
cd "$build"
cl -nologo -MD -W3 -I"$(win "$stage/include")" "$(win "$here/verify.c")" -Fe:verify.exe \
  -link -libpath:"$(win "$stage/lib")" avcodec.lib avformat.lib avutil.lib swscale.lib
PATH="$stage/bin:$PATH" ./verify.exe | tee "$build/verify.txt"

# cl prints its banner, with the version, to stderr.
compiler=$(cl 2>&1 | tr -d '\r' | grep -m 1 Version || true)
{
  echo "$name-win64: FFmpeg $FFMPEG_VERSION, LGPL version 2.1 or later, MSVC x64 shared."
  echo "Built by https://github.com/${GITHUB_REPOSITORY:-adamdry/celerbeam-deps} at ${GITHUB_SHA:-$(git -C "$here" rev-parse HEAD 2>/dev/null || echo unknown)}"
  echo "Runner: ${ImageOS:-local} ${ImageVersion:-}"
  echo "Compiler: $compiler"
  echo
  echo "Sources (SHA-256):"
  echo "  ffmpeg-$FFMPEG_VERSION.tar.xz $FFMPEG_SHA256 (no patches)"
  echo "  nv-codec-headers-$NVCODEC_VERSION.tar.gz $NVCODEC_SHA256"
  echo "  AMF-headers-v$AMF_VERSION.tar.gz $AMF_SHA256"
  echo "  libvpl-$LIBVPL_VERSION.tar.gz $LIBVPL_SHA256"
  echo "  nasm-$NASM_VERSION-win64.zip $NASM_SHA256 (build tool)"
  echo
  echo "Configure flags:"
  printf '  %s\n' "${flags[@]}"
  echo
  cat "$build/verify.txt"
} > "$stage/BUILDINFO.txt"
cp "$stage/BUILDINFO.txt" "$dist/$name-buildinfo.txt"

cd "$work/stage"
zip -q -r -9 -X "$dist/$name-win64.zip" "$name-win64"
# Debug symbols for the DLLs, for crash reports.
mkdir -p "$work/stage/$name-win64-pdb"
find "$build/ffmpeg" -name '*-[0-9]*.pdb' -exec cp {} "$work/stage/$name-win64-pdb/" \;
if compgen -G "$work/stage/$name-win64-pdb/*.pdb" > /dev/null; then
  zip -q -r -9 -X "$dist/$name-win64-pdb.zip" "$name-win64-pdb"
fi

# The corresponding source, for the LGPL: FFmpeg's, and the libraries and headers built in.
cp "$dl/ffmpeg-$FFMPEG_VERSION.tar.xz" "$dl/nv-codec-headers-$NVCODEC_VERSION.tar.gz" \
  "$dl/AMF-headers-v$AMF_VERSION.tar.gz" "$dl/libvpl-$LIBVPL_VERSION.tar.gz" "$dist/"

cd "$dist"
sha256sum -- * > SHA256SUMS
cat SHA256SUMS
ls -l
