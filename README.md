# celerbeam-deps

Prebuilt dependencies for [Celerbeam](https://github.com/adamdry/celerbeam): FFmpeg, LGPL 2.1 and trimmed to what the app uses, for Windows x64 and Linux x86-64, and OpenSSL 3 for Windows x64. Each is built once by GitHub Actions in this repository and published as a GitHub Release, with a `SHA256SUMS` file. Celerbeam's CI downloads a release pinned by SHA-256 and builds nothing itself.

| Release tag | Contents | Licence |
| --- | --- | --- |
| `ffmpeg-8.1.3-lgpl2.1-linux-r2` | r1 with the MJPEG decoder, for USB cameras | LGPL-2.1-or-later |
| `ffmpeg-8.1.3-lgpl2.1-r2` | r1 with the MJPEG decoder, for USB cameras | LGPL-2.1-or-later |
| `ffmpeg-8.1.3-lgpl2.1-linux-r1` | FFmpeg 8.1.3 for Linux x86-64, built on Ubuntu 22.04: the same libraries and components, with VAAPI. See [Linux](#linux) | LGPL-2.1-or-later |
| `ffmpeg-8.1.3-lgpl2.1-r1` | FFmpeg 8.1.3: avcodec, avformat, avutil and swscale DLLs, import libraries and headers. 8.1 puts `h264_mf` in low-latency mode on `AV_CODEC_FLAG_LOW_DELAY`, so it holds no frames back | LGPL-2.1-or-later |
| `ffmpeg-8.0.3-lgpl2.1-r1` | FFmpeg 8.0.3, the same build | LGPL-2.1-or-later |
| `openssl-3.6.5-r1` | OpenSSL 3.6.5: libcrypto and libssl DLLs, import libraries, headers and `openssl.exe` | Apache-2.0 |

Tags are `ffmpeg-<version>-lgpl2.1-r<n>` (Windows), `ffmpeg-<version>-lgpl2.1-linux-r<n>` (Linux) and `openssl-<version>-r<n>`. The revision counts rebuilds of the same upstream version, for each platform. A release is never replaced: a rebuild gets a new revision.

## FFmpeg

Built with MSVC (`--toolchain=msvc`, from MSYS2's shell) as shared DLLs against the DLL C runtime (`/MD`). It is C, so its ABI is the MSVC app's. The FFmpeg source is unpatched.

### What's in

- **Libraries:** avcodec, avformat, avutil and swscale. avdevice, avfilter, swresample and the command-line programs are not built.
- **Decoders:** `h264` with its parser, with the `h264_d3d11va`, `h264_d3d11va2` and `h264_dxva2` hwaccels, and `mpeg4`.
- **Encoders:**
  - `h264_nvenc`, NVIDIA. It needs driver 531.61 or later.
  - `h264_amf`, AMD.
  - `h264_qsv`, Intel, through the oneVPL dispatcher.
  - `h264_mf`, Media Foundation.
  - `mpeg4`.
- **Hardware device types:** `d3d11va`, `dxva2`, `qsv`, plus `cuda` and `amf`, which come with NVENC and AMF.
- **Containers:**
  - demuxers: `mov` (MP4 and MOV) and `matroska`;
  - muxers: `mp4`, `mov` and `matroska`;
  - the `file` protocol, and no network.

The MPEG-4 Part 2 codec and the muxers are there because Celerbeam's tests write footage and read it back. The `av1_frame_split` bitstream filter is there only so that MSVC compiles the `mov` muxer: without some AV1 or APV component, FFmpeg 8.0's and 8.1's `libavformat/cbs.c` has an empty array. Everything else is disabled with `--disable-everything` and `--disable-autodetect`. GPL, version 3 and nonfree code is never enabled.

### Configure flags

The flags are in [`ffmpeg/configure-flags.txt`](ffmpeg/configure-flags.txt), and the build adds `--prefix` and the include path for the AMF headers:

```
--toolchain=msvc --arch=x86_64 --target-os=win64 --enable-shared --disable-static
--extra-cflags=-MD --extra-cxxflags=-MD --pkg-config=pkgconf --pkg-config-flags=--static
--disable-autodetect --enable-w32threads
--disable-programs --disable-doc --disable-network --disable-avdevice --disable-avfilter --disable-swresample
--disable-everything
--enable-decoder=h264 --enable-parser=h264
--enable-d3d11va --enable-dxva2 --enable-hwaccel=h264_d3d11va,h264_d3d11va2,h264_dxva2
--enable-decoder=mjpeg --enable-parser=mjpeg
--enable-ffnvcodec --enable-nvenc --enable-amf --enable-libvpl --enable-mediafoundation
--enable-encoder=h264_nvenc,h264_amf,h264_qsv,h264_mf
--enable-protocol=file --enable-demuxer=mov,matroska
--enable-encoder=mpeg4 --enable-decoder=mpeg4 --enable-parser=mpeg4video --enable-muxer=mp4,mov,matroska
--enable-bsf=av1_frame_split
```

### Built in

Every download is pinned by SHA-256 in [`ffmpeg/pins.env`](ffmpeg/pins.env).

| Input | Version | Licence | How it's used |
| --- | --- | --- | --- |
| [FFmpeg](https://ffmpeg.org/) | 8.1.3 | LGPL-2.1-or-later | the libraries |
| [nv-codec-headers](https://github.com/FFmpeg/nv-codec-headers) | 12.1.14.1 | MIT | headers only. NVENC is loaded from the driver at run time |
| [AMF headers](https://github.com/GPUOpen-LibrariesAndSDKs/AMF) | 1.4.36 | MIT | headers only. AMF is loaded from the driver at run time |
| [libvpl](https://github.com/intel/libvpl) | 2.16.0 | MIT | the dispatcher, linked statically into avcodec |
| [NASM](https://www.nasm.us/) | 2.16.03 | BSD-2-Clause | build tool only |

The header versions are the oldest that FFmpeg 8.0 and 8.1 accept, so the oldest drivers still work.

### Linux

Built with GCC as shared libraries (`libavcodec.so.62` and so on) by [`ffmpeg/linux/build.sh`](ffmpeg/linux/build.sh), in the `ubuntu:22.04` container that [`ffmpeg/linux/pins.env`](ffmpeg/linux/pins.env) pins by digest, so the libraries need glibc 2.35 or older and load on Ubuntu 22.04 and later. The `load` job checks that on 22.04 and 24.04. The FFmpeg source, the NVENC and AMF headers and libvpl are the Windows build's, from [`ffmpeg/pins.env`](ffmpeg/pins.env); GCC, NASM and the libva and libdrm headers come from the image's archive, and `BUILDINFO.txt` records their versions.

The flags are in [`ffmpeg/linux/configure-flags.txt`](ffmpeg/linux/configure-flags.txt): the Windows build's libraries and components, with these differences:

- **Decoder hwaccel:** `h264_vaapi`, and libdrm, so VAAPI frames map to DRM PRIME. No D3D11VA or DXVA2.
- **Encoders:** `h264_vaapi` in place of `h264_mf`. `h264_nvenc`, `h264_amf`, `h264_qsv` and `mpeg4` are the same.
- **Hardware device types:** `vaapi`, `drm`, `qsv` and `amf`.
- `--enable-pthreads` in place of `--enable-w32threads`, and no `av1_frame_split`, which only MSVC needs.

The libraries link the system's `libva.so.2`, `libva-drm.so.2` and `libdrm.so.2` (all MIT), and `libstdc++.so.6` for the libvpl dispatcher.

`ffmpeg-<version>-lgpl2.1-linux-r<n>-x86_64.tar.xz` holds one directory of the same name:

```
lib/       libavcodec.so* libavformat.so* libavutil.so* libswscale.so*, stripped, with
           debuglinks; pkgconfig/ with relocatable .pc files
include/   libavcodec/ libavformat/ libavutil/ libswscale/
licenses/  as in the Windows zip
BUILDINFO.txt
```

The release also has `…-x86_64-debug.tar.xz`, the libraries' debug info, and the same sources, configure log, build info and `SHA256SUMS` as Windows. The same `verify.c` checks it.

### The zip

`ffmpeg-<version>-lgpl2.1-r<n>-win64.zip` holds one directory, `ffmpeg-<version>-lgpl2.1-r<n>-win64/`:

```
bin/       avcodec-62.dll avformat-62.dll avutil-60.dll swscale-9.dll
lib/       avcodec.lib avformat.lib avutil.lib swscale.lib (import libraries), and the .def files
include/   libavcodec/ libavformat/ libavutil/ libswscale/
licenses/  FFmpeg's LGPL 2.1 and LICENSE.md, and the libvpl, NVENC and AMF header licences
BUILDINFO.txt
```

### Release assets

Each FFmpeg release also has:

- `…-win64-pdb.zip`: the DLLs' debug symbols.
- The exact source of everything built in:
  - `ffmpeg-<version>.tar.xz`, FFmpeg's own release tarball, unpatched;
  - `nv-codec-headers-*.tar.gz`;
  - `AMF-headers-*.tar.gz`;
  - `libvpl-*.tar.gz`.
- `…-config.log`: FFmpeg's configure log.
- `…-buildinfo.txt`: the flags, the inputs' SHA-256s, the compiler, and what the build contains.
- `SHA256SUMS`.

Together they satisfy the LGPL's source offer for the FFmpeg binaries.

### The licence check

The build compiles [`ffmpeg/verify.c`](ffmpeg/verify.c) against the packaged headers and import libraries, and runs it against the packaged DLLs. The build fails if any of these isn't true:

- `avcodec_license()`, `avformat_license()`, `avutil_license()` and `swscale_license()` each return `LGPL version 2.1 or later`;
- the configuration has no `--enable-gpl`, `--enable-version3` or `--enable-nonfree`;
- every component listed above is present.

## OpenSSL

OpenSSL 3.6.5, unpatched, built with `perl Configure VC-WIN64A shared no-tests no-docs no-makedepend`, then `nmake` and `nmake install_sw`. NASM provides the assembly, and Strawberry Perl, from the runner image, runs Configure. The prefix and OPENSSLDIR are OpenSSL's Windows defaults, `C:\Program Files\OpenSSL` and `C:\Program Files\Common Files\SSL`. Only an administrator can write there, so nobody else can plant a config file or module where libcrypto looks for one. The build is installed with `DESTDIR` and packaged from there.

`openssl-<version>-r<n>-win64.zip` holds `openssl-<version>-r<n>-win64/`:

```
bin/       libcrypto-3-x64.dll libssl-3-x64.dll openssl.exe c_rehash.pl, and their .pdb files
lib/       libcrypto.lib libssl.lib, ossl-modules/ and engines-3/
include/   openssl/
LICENSE.txt BUILDINFO.txt
```

The release also has the source tarball, `openssl-<version>-buildinfo.txt` and `SHA256SUMS`. The build fails unless `openssl.exe version` and `opensslv.h` report the pinned version.

## Reproducing a build

Everything runs on GitHub's runners, with no secrets: `windows-latest` for Windows, and `ubuntu-24.04` running the pinned 22.04 container for Linux. To rebuild a release, run its workflow, `ffmpeg` or `openssl`, from the Actions tab on the tag's commit. The assets come out as a workflow artifact. Locally, on Windows:

- **FFmpeg:** from an MSYS2 shell that inherits a Visual Studio 2022 x64 developer environment (`MSYS2_PATH_TYPE=inherit`), with `make diffutils pkgconf zip unzip` installed and `/usr/bin/link.exe` out of the way, run `ffmpeg/build.sh work`.
- **FFmpeg for Linux:** with Docker, `docker run --rm -v "$PWD:/src" -w /src <LINUX_IMAGE> ./ffmpeg/linux/build.sh work`.
- **OpenSSL:** from a PowerShell x64 developer prompt with Strawberry Perl on `PATH`, run `openssl/build.ps1 -Work work`.

Assets land in `work/dist/`. The zips aren't byte-identical between builds, because of timestamps, but their contents are built the same way from the same inputs.

### A new version

1. Change the version, URL and SHA-256 in `ffmpeg/pins.env` or `openssl/pins.env`, and reset the revisions to 1 (`FFMPEG_REVISION`, and `FFMPEG_LINUX_REVISION` in `ffmpeg/linux/pins.env`). If only one platform's flags, headers or image change, bump its revision instead.
2. Open a pull request. The workflow builds and runs the checks.
3. Merge it, then tag `main` with the new name and push the tag. The build checks that the tag matches the pins, then publishes the release.

## Licence

The build scripts in this repository are MIT: see [LICENSE](LICENSE). The binaries in the releases are under their own licences: FFmpeg is LGPL-2.1-or-later and OpenSSL is Apache-2.0. The notices for both, and for the headers and libraries built in, are in each zip.
