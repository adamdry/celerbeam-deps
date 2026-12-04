#!/usr/bin/env bash
# Builds FFmpeg (LGPL 2.1, trimmed) as Linux x86-64 shared libraries and packages it, with
# everything a release needs: the tarball, its debug info, every source it was built from, the
# configure log, a build-info file and SHA256SUMS. Run as root in the container ffmpeg/linux/pins.env
# names (Ubuntu 22.04, so the libraries load on 22.04 and later); .github/workflows/ffmpeg-linux.yml
# does that. It installs its build tools with apt.
#
#   ffmpeg/linux/build.sh [work-dir]      default: ./work. Assets land in <work-dir>/dist.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=ffmpeg/pins.env
. "$here/../pins.env"
# shellcheck source=ffmpeg/linux/pins.env
. "$here/pins.env"
work=$(mkdir -p "${1:-work}" && cd "${1:-work}" && pwd)
name="ffmpeg-${FFMPEG_VERSION}-lgpl2.1-linux-r${FFMPEG_LINUX_REVISION}"
pkg="$name-x86_64"
dl="$work/dl" src="$work/src" deps="$work/deps" build="$work/build" stage="$work/stage/$pkg"
dist="$work/dist"
rm -rf "$src" "$deps" "$build" "$work/stage" "$dist"
mkdir -p "$dl" "$src" "$deps/include" "$deps/lib/pkgconfig" "$build" "$stage" "$dist"

# The build tools, from the pinned image's archive. libva and libdrm are linked dynamically: they
# are on every Linux desktop that has a GPU driver (both MIT).
export DEBIAN_FRONTEND=noninteractive
tools=(ca-certificates curl xz-utils make gcc g++ binutils nasm pkg-config cmake ninja-build
  libva-dev libdrm-dev)
apt-get update -q
apt-get install -y -q --no-install-recommends "${tools[@]}"
. /etc/os-release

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

for archive in "ffmpeg-$FFMPEG_VERSION.tar.xz" "nv-codec-headers-$NVCODEC_VERSION.tar.gz" \
  "AMF-headers-v$AMF_VERSION.tar.gz" "libvpl-$LIBVPL_VERSION.tar.gz"; do
  tar -xf "$dl/$archive" -C "$src" --no-same-owner
done
nasm -v

# NVENC headers (header-only, loaded at run time from the NVIDIA driver).
make -C "$src/nv-codec-headers-$NVCODEC_VERSION" PREFIX="$deps" install

# AMF headers (header-only, loaded at run time from the AMD driver).
cp -r "$src/amf-headers-v$AMF_VERSION/AMF" "$deps/include/"

# The VPL dispatcher, static and position-independent, linked into avcodec and avutil. It
# loads the Intel runtime with dlopen.
cmake -S "$src/libvpl-$LIBVPL_VERSION" -B "$build/libvpl" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF \
  -DINSTALL_EXAMPLES=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_INSTALL_PREFIX="$deps"
cmake --build "$build/libvpl"
cmake --install "$build/libvpl"
# The dispatcher is C++ and loads the runtime with dlopen: whoever links it statically needs both.
sed -i -e 's|^Libs:.*|Libs: -L${libdir} -lvpl -ldl -lstdc++|' "$deps/lib/pkgconfig/vpl.pc"
cat "$deps/lib/pkgconfig/vpl.pc" "$deps/lib/pkgconfig/ffnvcodec.pc"

# FFmpeg.
mapfile -t flags < <(sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$here/configure-flags.txt")
prefix="$work/install"
rm -rf "$prefix"
mkdir "$build/ffmpeg" && cd "$build/ffmpeg"
export PKG_CONFIG_PATH="$deps/lib/pkgconfig"
"$src/ffmpeg-$FFMPEG_VERSION/configure" --prefix="$prefix" "${flags[@]}" \
  --extra-cflags="-I$deps/include" || { tail -n 80 ffbuild/config.log; exit 1; }
cp ffbuild/config.log "$dist/$name-config.log"
make -j"$(nproc)"
make install

# The layout CELERBEAM_FFMPEG_ROOT expects: include/, and lib/lib<name>.so with its soname links.
cp -r "$prefix/include" "$stage/"
mkdir -p "$stage/lib/pkgconfig"
cp -a "$prefix"/lib/lib*.so* "$stage/lib/"
# pkg-config files that work wherever the tarball is unpacked.
for pc in "$prefix"/lib/pkgconfig/lib*.pc; do
  sed -e 's|^prefix=.*|prefix=${pcfiledir}/../..|' -e 's|^libdir=.*|libdir=${prefix}/lib|' \
    -e 's|^includedir=.*|includedir=${prefix}/include|' "$pc" > "$stage/lib/pkgconfig/$(basename "$pc")"
done

# The debug info goes in its own tarball, for crash reports; each library keeps a debuglink to it.
mkdir -p "$work/stage/$pkg-debug"
for lib in "$stage"/lib/lib*.so.*.*.*; do
  base=$(basename "$lib")
  objcopy --only-keep-debug "$lib" "$work/stage/$pkg-debug/$base.debug"
  strip --strip-debug --strip-unneeded "$lib"
  (cd "$work/stage/$pkg-debug" && objcopy --add-gnu-debuglink="$base.debug" "$lib")
done

mkdir -p "$stage/licenses"
cp "$src/ffmpeg-$FFMPEG_VERSION/COPYING.LGPLv2.1" "$stage/licenses/FFmpeg-COPYING.LGPLv2.1.txt"
cp "$src/ffmpeg-$FFMPEG_VERSION/LICENSE.md" "$stage/licenses/FFmpeg-LICENSE.md"
cp "$src/libvpl-$LIBVPL_VERSION/LICENSE" "$stage/licenses/libvpl-LICENSE.txt"
# The two header packages carry their licence in each header.
sed -n '1,/\*\//p' "$deps/include/ffnvcodec/nvEncodeAPI.h" > "$stage/licenses/nv-codec-headers-LICENSE.txt"
sed -n '/^\/\//!q;p' "$deps/include/AMF/core/Factory.h" > "$stage/licenses/AMF-LICENSE.txt"

# Prove the packaged libraries are what they should be, against the tarball's own files.
cd "$build"
gcc -O2 -Wall -I"$stage/include" "$here/../verify.c" -o verify -L"$stage/lib" \
  -Wl,-rpath,"$stage/lib" -lavcodec -lavformat -lavutil -lswscale
./verify | tee "$build/verify.txt"

# What the libraries need from the system: the shared libraries outside the tarball, and the
# newest glibc symbol version, which must be the base image's or older.
needed=$(for lib in "$stage"/lib/lib*.so.*.*.*; do
  objdump -p "$lib" | awk '/NEEDED/ { print $2 }'
done | sort -u | grep -v -E '^lib(avcodec|avformat|avutil|swscale)\.so' | tr '\n' ' ')
newest_glibc=$(objdump -T "$stage"/lib/lib*.so.*.*.* | grep -o 'GLIBC_[0-9.]*' | sort -u -V | tail -n 1)
glibc=$(ldd --version | head -n 1 | grep -o '[0-9.]*$')
if [ "$(printf '%s\n%s\n' "${newest_glibc#GLIBC_}" "$glibc" | sort -V | tail -n 1)" != "$glibc" ]; then
  echo "the libraries need $newest_glibc, newer than the base image's glibc $glibc" >&2
  exit 1
fi

{
  echo "$pkg: FFmpeg $FFMPEG_VERSION, LGPL version 2.1 or later, Linux x86-64 shared."
  echo "Built by https://github.com/${GITHUB_REPOSITORY:-adamdry/celerbeam-deps} at ${GITHUB_SHA:-$(git -C "$here" rev-parse HEAD 2>/dev/null || echo unknown)}"
  echo "Container: $LINUX_IMAGE ($PRETTY_NAME, glibc $glibc)"
  echo "Compiler: $(gcc --version | head -n 1)"
  echo "Needs: $needed"
  echo "Newest glibc symbol: $newest_glibc"
  echo
  echo "Sources (SHA-256):"
  echo "  ffmpeg-$FFMPEG_VERSION.tar.xz $FFMPEG_SHA256 (no patches)"
  echo "  nv-codec-headers-$NVCODEC_VERSION.tar.gz $NVCODEC_SHA256"
  echo "  AMF-headers-v$AMF_VERSION.tar.gz $AMF_SHA256"
  echo "  libvpl-$LIBVPL_VERSION.tar.gz $LIBVPL_SHA256"
  echo
  echo "Build packages (Ubuntu archive):"
  dpkg-query -W -f '  ${Package} ${Version}\n' "${tools[@]}" | sort
  echo
  echo "Configure flags:"
  printf '  %s\n' "${flags[@]}"
  echo
  cat "$build/verify.txt"
} > "$stage/BUILDINFO.txt"
cp "$stage/BUILDINFO.txt" "$dist/$name-buildinfo.txt"

# Owner, group and order fixed, so the tarballs differ between builds only in timestamps.
pack() { tar --sort=name --owner=0 --group=0 --numeric-owner -C "$work/stage" -cJf "$dist/$1.tar.xz" "$1"; }
pack "$pkg"
pack "$pkg-debug"

# The corresponding source, for the LGPL: FFmpeg's, and the libraries and headers built in.
cp "$dl/ffmpeg-$FFMPEG_VERSION.tar.xz" "$dl/nv-codec-headers-$NVCODEC_VERSION.tar.gz" \
  "$dl/AMF-headers-v$AMF_VERSION.tar.gz" "$dl/libvpl-$LIBVPL_VERSION.tar.gz" "$dist/"

cd "$dist"
sha256sum -- * > SHA256SUMS
cat SHA256SUMS
ls -l
