// Checks a packaged FFmpeg build: built and run against the package's own headers and libraries
// (the zip's import libraries and DLLs on Windows, the tarball's shared libraries on Linux). Fails (exit 1) unless every library says "LGPL version 2.1 or later", the
// configuration has no GPL, version3 or nonfree flag, and every component the app needs is in.
// Prints what is built, for the log.
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/avutil.h>
#include <libavutil/hwcontext.h>
#include <libswscale/swscale.h>
#include <stdio.h>
#include <string.h>

static int failures = 0;

static void fail(const char* what, const char* name) {
  fprintf(stderr, "FAIL: %s %s\n", what, name);
  ++failures;
}

static int decoder_has_device(const AVCodec* codec, enum AVHWDeviceType type) {
  for (int i = 0;; ++i) {
    const AVCodecHWConfig* config = avcodec_get_hw_config(codec, i);
    if (config == NULL) return 0;
    if (config->device_type == type && (config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)) return 1;
  }
}

int main(void) {
  static const char kLicence[] = "LGPL version 2.1 or later";
  const struct {
    const char* name;
    const char* licence;
  } libs[] = {
      {"libavcodec", avcodec_license()},
      {"libavformat", avformat_license()},
      {"libavutil", avutil_license()},
      {"libswscale", swscale_license()},
  };
  printf("FFmpeg %s\n", av_version_info());
  printf("configuration: %s\n", avcodec_configuration());
  for (size_t i = 0; i < sizeof libs / sizeof libs[0]; ++i) {
    printf("%s: %s\n", libs[i].name, libs[i].licence);
    if (strcmp(libs[i].licence, kLicence) != 0) fail("licence is not LGPL version 2.1 or later:", libs[i].name);
  }
  static const char* const kForbidden[] = {"--enable-gpl", "--enable-version3", "--enable-nonfree"};
  for (size_t i = 0; i < sizeof kForbidden / sizeof kForbidden[0]; ++i) {
    if (strstr(avcodec_configuration(), kForbidden[i]) != NULL) fail("configured with", kForbidden[i]);
  }

#ifdef _WIN32
  static const char* const kEncoders[] = {"h264_nvenc", "h264_amf", "h264_qsv", "h264_mf", "mpeg4"};
#else
  static const char* const kEncoders[] = {"h264_nvenc", "h264_amf", "h264_qsv", "h264_vaapi", "mpeg4"};
#endif
  for (size_t i = 0; i < sizeof kEncoders / sizeof kEncoders[0]; ++i) {
    if (avcodec_find_encoder_by_name(kEncoders[i]) == NULL) fail("no encoder", kEncoders[i]);
  }
  static const char* const kDecoders[] = {"h264", "mjpeg", "mpeg4"};
  for (size_t i = 0; i < sizeof kDecoders / sizeof kDecoders[0]; ++i) {
    if (avcodec_find_decoder_by_name(kDecoders[i]) == NULL) fail("no decoder", kDecoders[i]);
  }
  const AVCodec* h264 = avcodec_find_decoder(AV_CODEC_ID_H264);
#ifdef _WIN32
  if (h264 == NULL || !decoder_has_device(h264, AV_HWDEVICE_TYPE_D3D11VA)) fail("no hwaccel", "h264 d3d11va");
  if (h264 == NULL || !decoder_has_device(h264, AV_HWDEVICE_TYPE_DXVA2)) fail("no hwaccel", "h264 dxva2");
  static const char* const kDevices[] = {"d3d11va", "dxva2", "qsv"};
#else
  if (h264 == NULL || !decoder_has_device(h264, AV_HWDEVICE_TYPE_VAAPI)) fail("no hwaccel", "h264 vaapi");
  // drm: the app maps VAAPI frames to DRM PRIME.
  static const char* const kDevices[] = {"vaapi", "drm", "qsv"};
#endif
  for (size_t i = 0; i < sizeof kDevices / sizeof kDevices[0]; ++i) {
    if (av_hwdevice_find_type_by_name(kDevices[i]) == AV_HWDEVICE_TYPE_NONE) fail("no hwdevice", kDevices[i]);
  }
  static const char* const kDemuxers[] = {"mov", "matroska"};
  for (size_t i = 0; i < sizeof kDemuxers / sizeof kDemuxers[0]; ++i) {
    if (av_find_input_format(kDemuxers[i]) == NULL) fail("no demuxer", kDemuxers[i]);
  }
  static const char* const kMuxers[] = {"mp4", "mov", "matroska"};
  for (size_t i = 0; i < sizeof kMuxers / sizeof kMuxers[0]; ++i) {
    if (av_guess_format(kMuxers[i], NULL, NULL) == NULL) fail("no muxer", kMuxers[i]);
  }
  if (avio_find_protocol_name("file:x.mp4") == NULL) fail("no protocol", "file");

  void* it = NULL;
  const AVCodec* codec;
  printf("codecs:");
  while ((codec = av_codec_iterate(&it)) != NULL) printf(" %s(%s)", codec->name, av_codec_is_encoder(codec) ? "enc" : "dec");
  printf("\nhwdevices:");
  for (enum AVHWDeviceType t = av_hwdevice_iterate_types(AV_HWDEVICE_TYPE_NONE); t != AV_HWDEVICE_TYPE_NONE;
       t = av_hwdevice_iterate_types(t)) {
    printf(" %s", av_hwdevice_get_type_name(t));
  }
  const AVInputFormat* in;
  const AVOutputFormat* out;
  printf("\ndemuxers:");
  it = NULL;
  while ((in = av_demuxer_iterate(&it)) != NULL) printf(" %s", in->name);
  printf("\nmuxers:");
  it = NULL;
  while ((out = av_muxer_iterate(&it)) != NULL) printf(" %s", out->name);
  printf("\n");

  if (failures != 0) {
    fprintf(stderr, "%d check(s) failed\n", failures);
    return 1;
  }
  printf("verify: OK, %s\n", kLicence);
  return 0;
}
