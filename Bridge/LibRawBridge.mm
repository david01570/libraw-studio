#import "LibRawBridge.h"
#import <UIKit/UIKit.h>
#include <cmath>
#include <cstring>
#include "libraw/libraw.h"

@implementation LBRMetadata
@end

@implementation LBRDecodeResult
@end

static NSString *LBRString(const char *s) {
  if (!s || !s[0]) return @"";
  NSString *value = [NSString stringWithUTF8String:s];
  return value ? value : @"";
}

static LBRMetadata *LBRMetadataFrom(LibRaw &raw) {
  LBRMetadata *m = [[LBRMetadata alloc] init];
  m.make = LBRString(raw.imgdata.idata.make);
  m.model = LBRString(raw.imgdata.idata.model);
  m.lens = LBRString(raw.imgdata.lens.Lens);
  if (m.lens.length == 0) m.lens = LBRString(raw.imgdata.lens.makernotes.Lens);
  m.software = LBRString(raw.imgdata.idata.software);
  m.width = raw.imgdata.sizes.width;
  m.height = raw.imgdata.sizes.height;
  m.rawWidth = raw.imgdata.sizes.raw_width;
  m.rawHeight = raw.imgdata.sizes.raw_height;
  m.iso = raw.imgdata.other.iso_speed;
  m.shutter = raw.imgdata.other.shutter;
  m.aperture = raw.imgdata.other.aperture;
  m.focalLength = raw.imgdata.other.focal_len;
  m.focalLength35 = raw.imgdata.lens.FocalLengthIn35mmFormat;
  m.timestamp = (NSTimeInterval)raw.imgdata.other.timestamp;
  libraw_gps_info_t &gps = raw.imgdata.other.parsed_gps;
  m.hasGPS = gps.gpsparsed != 0;
  if (m.hasGPS) {
    double lat = gps.latitude[0] + gps.latitude[1] / 60.0 + gps.latitude[2] / 3600.0;
    double lon = gps.longitude[0] + gps.longitude[1] / 60.0 + gps.longitude[2] / 3600.0;
    if (gps.latref == 'S') lat = -lat;
    if (gps.longref == 'W') lon = -lon;
    m.latitude = lat;
    m.longitude = lon;
  }
  m.libRawVersion = [NSString stringWithUTF8String:LibRaw::version()];
  return m;
}

@implementation LibRawBridge

+ (NSString *)version {
  return [NSString stringWithUTF8String:LibRaw::version()];
}

+ (NSArray<NSString *> *)supportedCameras {
  NSMutableArray<NSString *> *result = [NSMutableArray array];
  const char **list = LibRaw::cameraList();
  int count = LibRaw::cameraCount();
  for (int i = 0; i < count && list && list[i]; i++) {
    [result addObject:LBRString(list[i])];
  }
  return result;
}

+ (LBRMetadata *)metadataForPath:(NSString *)path
                    errorMessage:(NSString **)errorMessage {
  LibRaw raw;
  int rc = raw.open_file(path.fileSystemRepresentation);
  if (rc != LIBRAW_SUCCESS) {
    if (errorMessage) {
      *errorMessage = [NSString stringWithFormat:@"LibRaw n'a pas reconnu ce fichier (%s).",
                                                 libraw_strerror(rc)];
    }
    return nil;
  }
  LBRMetadata *m = LBRMetadataFrom(raw);
  raw.recycle();
  return m;
}

+ (NSData *)thumbnailJPEGForPath:(NSString *)path {
  LibRaw raw;
  if (raw.open_file(path.fileSystemRepresentation) != LIBRAW_SUCCESS) return nil;
  if (raw.unpack_thumb() != LIBRAW_SUCCESS) return nil;
  int err = 0;
  libraw_processed_image_t *thumb = raw.dcraw_make_mem_thumb(&err);
  if (!thumb) return nil;
  NSData *data = nil;
  if (thumb->type == LIBRAW_IMAGE_JPEG) {
    data = [NSData dataWithBytes:thumb->data length:thumb->data_size];
  } else if (thumb->type == LIBRAW_IMAGE_BITMAP && thumb->colors >= 3 && thumb->bits == 8) {
    NSInteger w = thumb->width, h = thumb->height, colors = thumb->colors;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             kCGImageAlphaNoneSkipLast);
    if (ctx) {
      unsigned char *dst = (unsigned char *)CGBitmapContextGetData(ctx);
      for (NSInteger y = 0; y < h; y++) {
        for (NSInteger x = 0; x < w; x++) {
          const unsigned char *src = thumb->data + (y * w + x) * colors;
          unsigned char *d = dst + (y * w + x) * 4;
          d[0] = src[0]; d[1] = src[1]; d[2] = src[2]; d[3] = 255;
        }
      }
      CGImageRef img = CGBitmapContextCreateImage(ctx);
      if (img) {
        data = UIImageJPEGRepresentation([UIImage imageWithCGImage:img], 0.9);
        CGImageRelease(img);
      }
      CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
  }
  LibRaw::dcraw_clear_mem(thumb);
  raw.recycle();
  return data;
}

+ (LBRDecodeResult *)decodePath:(NSString *)path
                       halfSize:(BOOL)halfSize
                     exposureEV:(double)exposureEV
                    temperature:(double)temperature
                           tint:(double)tint
                        quality:(NSInteger)quality
              highlightRecovery:(BOOL)highlightRecovery
                   noiseReduction:(NSInteger)noiseReduction {
  LBRDecodeResult *result = [[LBRDecodeResult alloc] init];
  LibRaw raw;
  int rc = raw.open_file(path.fileSystemRepresentation);
  if (rc != LIBRAW_SUCCESS) {
    result.errorMessage = [NSString stringWithFormat:@"LibRaw n'a pas reconnu ce fichier (%s).",
                                                      libraw_strerror(rc)];
    return result;
  }
  result.metadata = LBRMetadataFrom(raw);

  libraw_output_params_t &p = raw.imgdata.params;
  p.output_color = 1;        // sRGB
  p.output_bps = 8;
  p.output_tiff = 0;
  p.half_size = halfSize ? 1 : 0;
  p.bright = (float)pow(2.0, exposureEV);
  p.no_auto_bright = 1;
  p.use_camera_matrix = 1;
  p.highlight = highlightRecovery ? 2 : 0;
  p.fbdd_noiserd = (int)MAX(0, MIN(2, noiseReduction));
  // Qualité de dématriçage LibRaw : 0 linéaire, 1 VNG, 2 PPG, 3 AHD, 11 DHT, 12 AAHD
  const int qualities[] = {0, 2, 3, 12};
  p.user_qual = qualities[MAX(0, MIN(3, quality))];
  if (fabs(temperature) < 0.5 && fabs(tint) < 0.5) {
    p.use_camera_wb = 1;
    p.use_auto_wb = 0;
  } else {
    p.use_camera_wb = 0;
    p.use_auto_wb = 0;
    double t = temperature / 100.0;   // chaud : plus de rouge, moins de bleu
    double g = tint / 100.0;          // positif : plus de magenta (moins de vert)
    p.user_mul[0] = (float)(2.0 * (1.0 + 0.45 * t));
    p.user_mul[1] = (float)(1.0 - 0.18 * g);
    p.user_mul[2] = (float)(1.6 * (1.0 - 0.45 * t));
    p.user_mul[3] = p.user_mul[1];
  }

  rc = raw.unpack();
  if (rc != LIBRAW_SUCCESS) {
    result.errorMessage = [NSString stringWithFormat:@"Décodage RAW impossible (%s).",
                                                      libraw_strerror(rc)];
    raw.recycle();
    return result;
  }
  rc = raw.dcraw_process();
  if (rc != LIBRAW_SUCCESS) {
    result.errorMessage = [NSString stringWithFormat:@"Développement RAW impossible (%s).",
                                                      libraw_strerror(rc)];
    raw.recycle();
    return result;
  }
  int err = 0;
  libraw_processed_image_t *image = raw.dcraw_make_mem_image(&err);
  if (!image || image->type != LIBRAW_IMAGE_BITMAP) {
    result.errorMessage = @"LibRaw n'a pas produit d'image exploitable.";
    if (image) LibRaw::dcraw_clear_mem(image);
    raw.recycle();
    return result;
  }
  result.width = image->width;
  result.height = image->height;
  result.colors = image->colors;
  result.bits = image->bits;
  result.rgbData = [NSData dataWithBytes:image->data length:image->data_size];
  LibRaw::dcraw_clear_mem(image);
  raw.recycle();
  return result;
}

@end
