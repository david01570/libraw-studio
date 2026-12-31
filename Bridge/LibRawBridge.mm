#import "LibRawBridge.h"
#import <UIKit/UIKit.h>
#include <cmath>
#include <cstring>
#include <exception>
#include "libraw/libraw.h"

// Durcissement 1.1 : LibRaw peut lever des exceptions C++ sur un fichier
// inattendu (photo normale, fichier corrompu). Non rattrapées dans du code
// Objective-C++, elles terminent l'app. Tout appel LibRaw est donc encadré,
// et toutes les dimensions/tailles sont validées avant usage.

@implementation LBRMetadata
@end

@implementation LBRDecodeResult
@end

static NSString *LBRString(const char *s, size_t maxLength) {
  if (!s || !s[0]) return @"";
  size_t length = strnlen(s, maxLength);
  NSString *value = [[NSString alloc] initWithBytes:s
                                             length:length
                                           encoding:NSUTF8StringEncoding];
  return value ? value : @"";
}

static BOOL LBRDimensionsSane(NSInteger width, NSInteger height) {
  if (width <= 0 || height <= 0) return NO;
  if (width > 30000 || height > 30000) return NO;
  return (int64_t)width * (int64_t)height <= 120000000LL;
}

static LBRMetadata *LBRMetadataFrom(LibRaw &raw) {
  LBRMetadata *m = [[LBRMetadata alloc] init];
  m.make = LBRString(raw.imgdata.idata.make, sizeof(raw.imgdata.idata.make));
  m.model = LBRString(raw.imgdata.idata.model, sizeof(raw.imgdata.idata.model));
  m.lens = LBRString(raw.imgdata.lens.Lens, sizeof(raw.imgdata.lens.Lens));
  if (m.lens.length == 0)
    m.lens = LBRString(raw.imgdata.lens.makernotes.Lens,
                       sizeof(raw.imgdata.lens.makernotes.Lens));
  m.software = LBRString(raw.imgdata.idata.software, sizeof(raw.imgdata.idata.software));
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
  try {
    const char *v = LibRaw::version();
    return v ? [NSString stringWithUTF8String:v] : @"?";
  } catch (...) {
    return @"?";
  }
}

+ (NSArray<NSString *> *)supportedCameras {
  NSMutableArray<NSString *> *result = [NSMutableArray array];
  try {
    const char **list = LibRaw::cameraList();
    int count = LibRaw::cameraCount();
    if (!list || count <= 0 || count > 100000) return result;
    for (int i = 0; i < count && list[i]; i++) {
      [result addObject:LBRString(list[i], 256)];
    }
  } catch (...) {
    return result;
  }
  return result;
}

+ (LBRMetadata *)metadataForPath:(NSString *)path
                    errorMessage:(NSString **)errorMessage {
  if (path.length == 0) {
    if (errorMessage) *errorMessage = @"Fichier introuvable.";
    return nil;
  }
  try {
    LibRaw raw;
    int rc = raw.open_file(path.fileSystemRepresentation);
    if (rc != LIBRAW_SUCCESS) {
      if (errorMessage) {
        *errorMessage = [NSString stringWithFormat:
            @"LibRaw n'a pas reconnu ce fichier (%s).", libraw_strerror(rc)];
      }
      return nil;
    }
    LBRMetadata *m = LBRMetadataFrom(raw);
    raw.recycle();
    if (!LBRDimensionsSane(m.width, m.height) &&
        !LBRDimensionsSane(m.rawWidth, m.rawHeight)) {
      if (errorMessage) *errorMessage = @"Dimensions du fichier illisibles ou trop grandes.";
      return nil;
    }
    return m;
  } catch (LibRaw_exceptions e) {
    if (errorMessage)
      *errorMessage = [NSString stringWithFormat:
          @"LibRaw a refusé ce fichier (exception %d).", (int)e];
    return nil;
  } catch (...) {
    if (errorMessage) *errorMessage = @"LibRaw a refusé ce fichier.";
    return nil;
  }
}

+ (NSData *)thumbnailJPEGForPath:(NSString *)path {
  if (path.length == 0) return nil;
  try {
    LibRaw raw;
    if (raw.open_file(path.fileSystemRepresentation) != LIBRAW_SUCCESS) return nil;
    if (raw.unpack_thumb() != LIBRAW_SUCCESS) return nil;
    int err = 0;
    libraw_processed_image_t *thumb = raw.dcraw_make_mem_thumb(&err);
    if (!thumb) return nil;
    NSData *data = nil;
    // Valider avant toute lecture : type, dimensions, taille du tampon.
    if (thumb->data && thumb->data_size > 0 && thumb->data_size <= 100 * 1024 * 1024 &&
        LBRDimensionsSane(thumb->width, thumb->height)) {
      if (thumb->type == LIBRAW_IMAGE_JPEG) {
        data = [NSData dataWithBytes:thumb->data length:thumb->data_size];
      } else if (thumb->type == LIBRAW_IMAGE_BITMAP && thumb->colors >= 3 &&
                 thumb->colors <= 4 && thumb->bits == 8 &&
                 (int64_t)thumb->data_size >=
                     (int64_t)thumb->width * thumb->height * thumb->colors) {
        NSInteger w = thumb->width, h = thumb->height, colors = thumb->colors;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = cs ? CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                                      kCGImageAlphaNoneSkipLast)
                              : NULL;
        if (ctx) {
          unsigned char *dst = (unsigned char *)CGBitmapContextGetData(ctx);
          if (dst) {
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
          }
          CGContextRelease(ctx);
        }
        if (cs) CGColorSpaceRelease(cs);
      }
    }
    LibRaw::dcraw_clear_mem(thumb);
    raw.recycle();
    return data;
  } catch (...) {
    return nil;
  }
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
  if (path.length == 0) {
    result.errorMessage = @"Fichier introuvable.";
    return result;
  }
  try {
    LibRaw raw;
    int rc = raw.open_file(path.fileSystemRepresentation);
    if (rc != LIBRAW_SUCCESS) {
      result.errorMessage = [NSString stringWithFormat:
          @"LibRaw n'a pas reconnu ce fichier (%s).", libraw_strerror(rc)];
      return result;
    }
    result.metadata = LBRMetadataFrom(raw);
    if (!LBRDimensionsSane(result.metadata.rawWidth, result.metadata.rawHeight) &&
        !LBRDimensionsSane(result.metadata.width, result.metadata.height)) {
      result.errorMessage = @"Dimensions du fichier illisibles ou trop grandes.";
      raw.recycle();
      return result;
    }

    libraw_output_params_t &p = raw.imgdata.params;
    p.output_color = 1;        // sRGB
    p.output_bps = 8;
    p.output_tiff = 0;
    p.half_size = halfSize ? 1 : 0;
    p.bright = (float)pow(2.0, MAX(-3.0, MIN(3.0, exposureEV)));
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
      double t = MAX(-100.0, MIN(100.0, temperature)) / 100.0;
      double g = MAX(-100.0, MIN(100.0, tint)) / 100.0;
      // Partir de la balance des blancs du boîtier (cam_mul) et la
      // corriger en douceur : un petit réglage auto ne doit pas tout
      // décaler comme le faisaient des multiplicateurs fixes.
      float baseR = raw.imgdata.color.cam_mul[0];
      float baseG = raw.imgdata.color.cam_mul[1];
      float baseB = raw.imgdata.color.cam_mul[2];
      float baseG2 = raw.imgdata.color.cam_mul[3];
      if (!(baseR > 0.1f && baseR < 20.0f)) baseR = 2.0f;
      if (!(baseG > 0.1f && baseG < 20.0f)) baseG = 1.0f;
      if (!(baseB > 0.1f && baseB < 20.0f)) baseB = 1.6f;
      if (!(baseG2 > 0.1f && baseG2 < 20.0f)) baseG2 = baseG;
      p.user_mul[0] = (float)(baseR * (1.0 + 0.35 * t));
      p.user_mul[1] = (float)(baseG * (1.0 - 0.15 * g));
      p.user_mul[2] = (float)(baseB * (1.0 - 0.35 * t));
      p.user_mul[3] = (float)(baseG2 * (1.0 - 0.15 * g));
    }

    rc = raw.unpack();
    if (rc != LIBRAW_SUCCESS) {
      result.errorMessage = [NSString stringWithFormat:
          @"Décodage RAW impossible (%s).", libraw_strerror(rc)];
      raw.recycle();
      return result;
    }
    rc = raw.dcraw_process();
    if (rc != LIBRAW_SUCCESS) {
      result.errorMessage = [NSString stringWithFormat:
          @"Développement RAW impossible (%s).", libraw_strerror(rc)];
      raw.recycle();
      return result;
    }
    int err = 0;
    libraw_processed_image_t *image = raw.dcraw_make_mem_image(&err);
    if (!image || image->type != LIBRAW_IMAGE_BITMAP || !image->data ||
        image->bits != 8 || image->colors < 3 || image->colors > 4 ||
        !LBRDimensionsSane(image->width, image->height) ||
        (int64_t)image->data_size <
            (int64_t)image->width * image->height * image->colors) {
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
  } catch (LibRaw_exceptions e) {
    result.rgbData = nil;
    result.errorMessage = [NSString stringWithFormat:
        @"LibRaw a refusé ce fichier (exception %d).", (int)e];
    return result;
  } catch (const std::bad_alloc &) {
    result.rgbData = nil;
    result.errorMessage = @"Mémoire insuffisante pour développer ce fichier.";
    return result;
  } catch (...) {
    result.rgbData = nil;
    result.errorMessage = @"Développement impossible pour ce fichier.";
    return result;
  }
}

@end
