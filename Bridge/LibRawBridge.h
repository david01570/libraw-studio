#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LBRMetadata : NSObject
@property(nonatomic, copy) NSString *make;
@property(nonatomic, copy) NSString *model;
@property(nonatomic, copy) NSString *lens;
@property(nonatomic, copy) NSString *software;
@property(nonatomic) NSInteger width;
@property(nonatomic) NSInteger height;
@property(nonatomic) NSInteger rawWidth;
@property(nonatomic) NSInteger rawHeight;
@property(nonatomic) double iso;
@property(nonatomic) double shutter;
@property(nonatomic) double aperture;
@property(nonatomic) double focalLength;
@property(nonatomic) double focalLength35;
@property(nonatomic) NSTimeInterval timestamp;
@property(nonatomic) BOOL hasGPS;
@property(nonatomic) double latitude;
@property(nonatomic) double longitude;
@property(nonatomic, copy) NSString *libRawVersion;
@end

@interface LBRDecodeResult : NSObject
@property(nonatomic, strong, nullable) NSData *rgbData;
@property(nonatomic) NSInteger width;
@property(nonatomic) NSInteger height;
@property(nonatomic) NSInteger colors;
@property(nonatomic) NSInteger bits;
@property(nonatomic, strong, nullable) LBRMetadata *metadata;
@property(nonatomic, copy, nullable) NSString *errorMessage;
@end

@interface LibRawBridge : NSObject
+ (NSString *)version;
+ (NSArray<NSString *> *)supportedCameras;
+ (nullable LBRMetadata *)metadataForPath:(NSString *)path
                             errorMessage:(NSString *_Nullable *_Nullable)errorMessage;
+ (nullable NSData *)thumbnailJPEGForPath:(NSString *)path;
/// Décode un RAW avec LibRaw. Ne modifie jamais le fichier source.
/// exposureEV: -3...+3, temperature/tint: -100...+100 (0 = balance boîtier),
/// quality: 0 rapide, 1 standard, 2 haute, 3 maximale.
+ (LBRDecodeResult *)decodePath:(NSString *)path
                       halfSize:(BOOL)halfSize
                     exposureEV:(double)exposureEV
                    temperature:(double)temperature
                           tint:(double)tint
                        quality:(NSInteger)quality
              highlightRecovery:(BOOL)highlightRecovery
                   noiseReduction:(NSInteger)noiseReduction;
@end

NS_ASSUME_NONNULL_END
